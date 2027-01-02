require 'net/http'
require 'uri'
require 'json'
require 'digest'
require 'nokogiri'

# Ports the ai_tools "RAG re-index" workflow: crawls the account's sites, extracts + chunks
# text, embeds it, then atomically swaps the live ai_tools_docs index for the account.
module Ai
  class RagIndexer
    TIMEOUT_MS = 20
    DEFAULT_MAX_PAGES = 300
    MAX_SITEMAPS = 50
    CHUNK_SIZE = 1200
    CHUNK_OVERLAP = 200
    CHUNKER_VERSION = 2
    MIN_CHUNK_CHARS = 10
    EMBED_BATCH = 64
    CRAWL_CONCURRENCY = 4
    PROGRESS_INTERVAL = 2
    UA = 'Mozilla/5.0 (compatible; RAGCrawler/1.0)'
    SKIP_EXT = /\.(pdf|jpe?g|png|gif|webp|avif|svg|ico|bmp|css|js|mjs|json|xml|rss|atom|txt|csv|zip|rar|7z|gz|tar|mp4|m4v|mov|avi|webm|mp3|wav|ogg|docx?|xlsx?|pptx?|woff2?|ttf|otf|eot)$/i
    SKIP_PATH = %r{/(wp-admin|wp-json|wp-content|wp-includes|feed|cart|checkout|my-account)(/|$)|/(wp-login|xmlrpc)\.php$}i

    def initialize(account, run)
      @account = account
      @run = run
      @account_id = account.id
      @cfg = HubConfig.load(@account_id)
      @rag = @cfg[:ai_tools_rag]
      retrieval = Ai::RagRetrievalSettings.resolve(@rag.to_h)
      @contextual_retrieval_enabled = retrieval['contextualRetrievalEnabled']
      @chunk_size = retrieval['chunkSize']
      @chunk_overlap = retrieval['chunkOverlap']
      @chunk_strategy = retrieval['chunkStrategy']
    end

    def embedding_migration_pending?
      Ai::RagEmbeddingIndex.request_dimensions(@rag) &&
        !Ai::RagEmbeddingIndex.migrated?(
          @account_id, rag_settings: @rag, model_providers: @cfg[:model_providers]
        )
    end

    # Indexes one uploaded file immediately, without touching website/URL docs.
    def self.index_file(account, hub_config, force: true, on_progress: nil)
      new(account, nil).index_file(hub_config, force: force, on_progress: on_progress)
    end

    def self.index_url_source(account, hub_config)
      new(account, nil).index_url_source(hub_config)
    end

    # Indexes one knowledge gap answer under its own `<source_key>#page=<id>` key, leaving every other entry untouched.
    def self.index_entry(account, source, key, text)
      new(account, nil).index_entry(source, key, text)
    end

    # Removes a file's docs/ledger entries. Used when a file source is deleted
    # or changed to a website/URL source.
    def self.cleanup_file(account_id, source_key)
      return false if source_key.blank?

      connection = ActiveRecord::Base.connection
      binds = { a: account_id, key: source_key, prefix: "#{source_key}#page=%" }
      connection.execute(AiToolsRagRun.sanitize_sql_array(
        ["DELETE FROM ai_tools_docs WHERE account_id = :a AND (metadata->>'site' = :key OR metadata->>'site' LIKE :prefix OR metadata->>'source' = :key)", binds]
      ))
      connection.execute(AiToolsRagRun.sanitize_sql_array(
        ['DELETE FROM ai_tools_rag_pages WHERE account_id = :a AND (url = :key OR url LIKE :prefix)', binds]
      ))
      connection.execute(AiToolsRagRun.sanitize_sql_array(
        ['DELETE FROM ai_tools_qa_cache WHERE account_id = :a', binds]
      ))
      Rails.logger.info("[Ai::RagFileIndexer] account=#{account_id} cleaned key=#{source_key}")
      true
    end

    # Replaces only one file source's rows in ai_tools_docs. Website/URL sources are
    # refreshed by the normal re-index; uploads are the manual refresh for files.
    def index_file(hub_config, force: false, on_progress: nil)
      ensure_ai_enabled!
      config = hub_config.value.presence || hub_config.default_value
      return false unless (config['source_type'].presence || 'website') == 'file'

      file = hub_config.rag_file
      return false unless file && file.content.present?

      key = config['source_key'].presence || "file://#{hub_config.id}"
      raw = file.content.to_s
      pages = file_pages(raw)
      return false if pages.empty?

      records = pages.map do |page|
        page_key = file_page_key(key, page[:number])
        html_file = file.filename.to_s.match?(/\.html?\z/i) || file.content_type.to_s.include?('html')
        text = if html_file
                 extract_text(page[:text], config['selector'], structured: @chunk_strategy == 'structured')
               else
                 page[:text]
               end
        title = html_file ? page_title(page[:text]) : nil
        build_page_records([{ site: page_key, url: page_key, selector: config['selector'], text: text, title: title }]).first
      end.compact
      return false if records.empty?

      unless force
        ledger = load_ledger
        existing = existing_chunk_counts
        unchanged = records.all? do |rec|
          entry = ledger[rec[:url]]
          entry && entry[:hash] == rec[:hash] && entry[:chunks] == rec[:chunks].length &&
            (rec[:chunks].empty? || existing[rec[:url]].to_i == entry[:chunks])
        end
        return false if unchanged
      end

      docs = records.flat_map { |record| docs_for_record(record) }
      on_progress&.call(0, 1, 'embedding')
      vectors, tokens = embed_vectors(docs)
      on_progress&.call(1, 1, 'indexing')

      connection.transaction do
        connection.execute(sanitize(
          "DELETE FROM ai_tools_docs WHERE account_id = :a AND (metadata->>'site' = :site OR metadata->>'site' LIKE :prefix)",
          a: @account_id, site: key, prefix: "#{key}#page=%"
        ))
        connection.execute(sanitize(
          'DELETE FROM ai_tools_rag_pages WHERE account_id = :a AND (url = :site OR url LIKE :prefix)',
          a: @account_id, site: key, prefix: "#{key}#page=%"
        ))
        vectors.each { |doc, vector| insert_row(doc, vector, 'ai_tools_docs') }
        update_ledger(records, [])
      end
      cut_over_new_account!
      if tokens.positive? || records.sum { |record| record[:contextual_tokens].to_i }.positive?
        usage = AiTools::RagReindexQuota.file_usage_for(@account_id, hub_config, key)
        AiTools::RagReindexQuota.record_tokens!(
          account_id: @account_id, tokens: tokens + records.sum { |record| record[:contextual_tokens].to_i },
          usage: usage, embedding_calls: 1,
          provider_cost_usd: records.sum { |record| record[:contextual_cost].to_f }
        )
      end
      clear_qa_cache

      Rails.logger.info("[Ai::RagFileIndexer] account=#{@account_id} file=#{file.filename} pages=#{records.length} chunks=#{docs.length} key=#{key}")
      true
    end

    def index_entry(source, key, text)
      ensure_ai_enabled!
      config = source.value.presence || source.default_value
      record = build_page_records([{ site: key, url: key, selector: config['selector'], text: text }]).first
      docs = docs_for_record(record)
      vectors, = embed_vectors(docs)
      connection.transaction do
        connection.execute(sanitize("DELETE FROM ai_tools_docs WHERE account_id = :a AND metadata->>'site' = :site", a: @account_id, site: key))
        vectors.each { |doc, vector| insert_row(doc, vector, 'ai_tools_docs') }
        update_ledger([record], [])
      end
      cut_over_new_account!
      clear_qa_cache
      docs.any?
    end

    # Only a full run's swap cuts an account over to the 1024 column, so an account that only ever indexed
    # single sources would never get vector search. An existing state means the embedding config changed,
    # which still needs a full re-index.
    def cut_over_new_account!
      return unless embedding_migration_pending?
      return if AiToolsRagEmbeddingState.exists?(account_id: @account_id)

      missing = sanitize('SELECT 1 FROM ai_tools_docs WHERE account_id = :a AND embedding_1024 IS NULL LIMIT 1', a: @account_id)
      return if connection.select_value(missing)

      Ai::RagEmbeddingIndex.mark_migrated!(@account_id, @rag['embeddingModel'], model_providers: @cfg[:model_providers])
    end

    def file_pages(raw)
      matches = raw.to_s.scan(/\[\[PAGE:(\d+)\]\]\s*(.*?)(?=\[\[PAGE:\d+\]\]|\z)/m)
      return [{ number: 1, text: raw.to_s }] if matches.empty?

      matches.map { |number, text| { number: number.to_i, text: text.to_s.strip } }
    end

    def file_page_key(key, number)
      "#{key}#page=#{number}"
    end

    # Re-fetches and replaces only one URL source's docs, without a full re-index run.
    # Callers must not run this while a full run is active: its swap would replace these docs.
    def index_url_source(hub_config)
      ensure_ai_enabled!
      config = hub_config.value.presence || hub_config.default_value
      return false unless config['source_type'].to_s == 'url' && config['enabled'] != false && config['reindex_enabled'] != false

      source = config.merge('id' => hub_config.id)
      key = source_key(source)
      page = url_source_page(source)
      rec = build_page_records([page]).first
      return false unless rec

      docs = docs_for_record(rec)
      vectors, tokens = embed_vectors(docs)

      connection.transaction do
        connection.execute(sanitize(
          "DELETE FROM ai_tools_docs WHERE account_id = :a AND metadata->>'site' = :site", a: @account_id, site: key
        ))
        vectors.each { |doc, vector| insert_row(doc, vector, 'ai_tools_docs') }
        update_ledger([rec], [])
      end
      cut_over_new_account!
      if tokens.positive? || rec[:contextual_tokens].to_i.positive?
        usage = AiTools::RagReindexQuota.file_usage_for(@account_id, hub_config, key, source_type: 'url')
        AiTools::RagReindexQuota.record_tokens!(
          account_id: @account_id, tokens: tokens + rec[:contextual_tokens].to_i, usage: usage, embedding_calls: 1,
          provider_cost_usd: rec[:contextual_cost].to_f
        )
      end
      clear_qa_cache

      Rails.logger.info("[Ai::RagIndexer] account=#{@account_id} url=#{page[:url]} chunks=#{docs.length} key=#{key}")
      true
    end

    def perform
      return if @account.suspended?
      ensure_ai_enabled!

      @resume = @run.reindex_pages.exists?
      @resume ? resume_run : start_run
    rescue StandardError => e
      raise if @run&.reload&.paused?

      log_failure(e)
      post_failure(e)
      raise
    end

    private

    def ensure_ai_enabled!
      return if Ai::Availability.enabled?(@account_id)

      raise Error.new(Ai::Availability::DISABLED_MESSAGE, status: :forbidden)
    end

    def verify_migration_digest!
      return unless @run

      digest = @run.embedding_migration_digest
      current_digest = Ai::RagEmbeddingIndex.migration_digest(@rag, @cfg[:model_providers])
      if digest.present? && digest != current_digest
        message = 'Embedding settings changed during this RAG re-index. Start a new re-index before resuming.'
        @run.update!(status: 'failed', error: message, finished_at: Time.current)
        raise message
      end
      return unless digest.blank? && embedding_migration_pending?

      @run.update!(embedding_migration_digest: current_digest)
    end

    def start_run
      verify_migration_digest!
      if enabled_sites.empty? && !embedding_migration_pending?
        finish_noop_run
        return
      end

      update_progress('crawling', pages_total: 0, pages_done: 0, pages_changed: 0, pages_reused: 0,
                                   chunks_embedded: 0, chunks_reused: 0, force: true)
      pages = crawl_sites
      # A source can be deleted (for example a reverted gap fix) while the crawl runs; its pages must not be indexed.
      pages = pages.select { |page| hub_config_id_for(page[:site]) }
      records = build_page_records(pages)
      raise 'No page content extracted - aborting so the live index is kept' if records.empty? && !embedding_migration_pending?
      AiTools::Limits.check_rag_pages!(@account_id, records.length)

      ledger = load_ledger
      existing = existing_chunk_counts
      seen_urls = records.map { |r| r[:url] }
      preserved_keys = expand_preserved_keys(Array(@cfg[:preserved_site_keys] || @cfg[:file_source_keys]))
      @removed_urls = (ledger.keys - seen_urls).reject { |url| preserved_url?(url, preserved_keys) }
      plans = records.map { |r| { record: r, unchanged: unchanged_page?(r, ledger, existing) } }
      changed_pages = plans.count { |p| !p[:unchanged] }
      reused_pages = plans.count { |p| p[:unchanged] }
      reused_chunks = plans.select { |p| p[:unchanged] }.sum { |p| p[:record][:chunks].length }
      @crawl_summary = @crawl_summary || []

      create_page_tasks!(plans)
      @run.update!(removed_urls: @removed_urls, crawl_summary: @crawl_summary,
                   pages_total: records.length, pages_done: records.length,
                   pages_changed: changed_pages, pages_reused: reused_pages,
                   chunks_reused: reused_chunks)
      update_progress('crawling', pages_total: records.length, pages_done: records.length,
                                   pages_changed: changed_pages, pages_reused: reused_pages,
                                   chunks_reused: reused_chunks, current_site: nil, current_page: nil,
                                   force: true)

      if changed_pages.zero? && @removed_urls.empty? && !embedding_migration_pending?
        @run.reindex_pages.update_all("status = 'success', chunks_embedded = chunk_count")
        update_progress('done', force: true)
        stats = index_stats
        log_success(stats)
        return
      end

      AiTools::RagReindexQuota.ensure_usage_rows!(@account_id, @run, crawlable_sources)
      prepare_staging
      process_pages
    end

    # Every source is inactive or frozen: keep the live index untouched and finish cleanly.
    def finish_noop_run
      update_progress('done', force: true)
      log_success(index_stats)
      Rails.logger.info("[Ai::RagIndexer] account=#{@account_id} no re-indexable sources; kept live index")
    end

    def resume_run
      verify_migration_digest!
      @run.update!(status: 'running', paused_at: nil, pause_reason: nil,
                   pending_pages: 0, pending_chunks: 0)
      raise 'The paused RAG staging table is missing; start a new re-index.' unless staging_exists?

      @crawl_summary = Array(@run.crawl_summary).map { |row| row.respond_to?(:symbolize_keys) ? row.symbolize_keys : row }
      @removed_urls = Array(@run.removed_urls)
      AiTools::RagReindexQuota.ensure_usage_rows!(@account_id, @run, crawlable_sources)
      process_pages
    end

    def process_pages
      tasks = @run.reindex_pages.order(:id).to_a
      tasks.each_with_index do |task, index|
        ensure_ai_enabled!
        next if task.status == 'success'

        if task.status == 'reused'
          copy_chunks(task.url)
          task.update!(status: 'success', chunks_embedded: task.chunk_count)
          update_progress('embedding', pages_done: index + 1, pages_total: tasks.length,
                                      chunks_reused: tasks.select { |row| row.status == 'success' }.sum(&:chunk_count))
          next
        end

        return false unless process_page(task)

        update_progress('embedding', pages_done: index + 1, pages_total: tasks.length,
                                     chunks_embedded: tasks.sum(&:chunks_embedded))
      end
      finalize_run(tasks)
    end

    def finalize_run(tasks)
      update_progress('swapping', chunks_embedded: tasks.sum(&:chunks_embedded), force: true)
      if embedding_migration_pending?
        return false unless backfill_missing_target_vectors!
      end

      swap
      update_ledger_from_tasks
      clear_qa_cache
      update_progress('done', force: true)
      stats = index_stats
      log_success(stats)
      post_report(build_report(stats))
    end

    def process_page(task)
      chunks = task.chunks
      start = task.chunks_embedded.to_i
      return complete_page(task) if start >= chunks.length
      return false unless settle_pending_credits!(task)
      return false unless record_contextual_usage!(task)

      while start < chunks.length
        unless AiTools::RagReindexQuota.available?(@account_id)
          pause_run!(task)
          return false
        end

        batch = chunks[start, EMBED_BATCH]
        response = embedding_call(@rag['embeddingModel'], batch)
        data = response['data']
        raise "Embedding batch failed (expected #{batch.length}, got #{Array(data).length})" unless data.is_a?(Array) && data.length == batch.length

        result = save_embedding_batch(task, batch, data, start, response)
        start += batch.length
        update_progress('embedding', current_page: task.url, chunks_embedded: @run.reindex_pages.sum(&:chunks_embedded))
        unless result[:ok]
          pause_run!(task)
          return false
        end
      end

      complete_page(task)
    end

    def backfill_missing_target_vectors!
      stage_preserved_chunks
      return pause_target_backfill!('') unless AiTools::RagReindexQuota.settle!(@account_id)[:ok]

      missing_target_vector_rows.group_by { |row| row['site'].to_s }.each do |site, rows|
        return false unless backfill_target_vector_group!(site, rows)
      end
      missing_target_vector_rows.empty?
    end

    def backfill_target_vector_group!(site, rows)
      hub_config_id = hub_config_id_for(site)
      raise "Cannot meter 1024-dimensional backfill for unknown RAG source #{site}" unless hub_config_id

      usage = AiTools::RagReindexQuota.ensure_usage_rows!(
        @account_id, @run, [{ hub_config_id: hub_config_id, source_key: site }]
      ).first
      rows.each_slice(EMBED_BATCH) do |batch|
        return pause_target_backfill!(site) unless AiTools::RagReindexQuota.available?(@account_id)
        return pause_target_backfill!(site) unless backfill_target_vector_batch!(batch, usage)[:ok]
      end
      true
    end

    def backfill_target_vector_batch!(batch, usage)
      contents = batch.map { |row| row['content'] }
      response = embedding_call(@rag['embeddingModel'], contents)
      data = response['data']
      raise "Embedding backfill failed (expected #{batch.length}, got #{Array(data).length})" unless data.is_a?(Array) && data.length == batch.length

      tokens = embedding_tokens(response, contents)
      result = nil
      connection.transaction do
        batch.each_with_index do |row, index|
          update_staging_target_vector(row['id'], normalize_embedding(data[index]['embedding']))
        end
        result = AiTools::RagReindexQuota.record_tokens!(
          account_id: @account_id, tokens: tokens, usage: usage, embedding_calls: 1,
          provider_cost_usd: response.dig('usage', 'cost')
        )
        @run.update!(
          embedding_tokens: @run.embedding_tokens.to_i + tokens,
          embedding_credits_charged: @run.embedding_credits_charged.to_i + result[:charged].to_i
        )
      end
      result
    end

    def stage_preserved_chunks
      keys = current_preserved_source_keys
      return if keys.empty?

      quoted_keys = keys.map { |key| connection.quote(key) }.join(', ')
      sql = "INSERT INTO #{staging_table} (account_id, \"pageContent\", metadata, embedding, embedding_1024) " \
            "SELECT docs.account_id, docs.\"pageContent\", docs.metadata, docs.embedding, NULL " \
            "FROM ai_tools_docs docs WHERE docs.account_id = :a AND docs.metadata->>'site' IN (#{quoted_keys}) " \
            "AND NOT EXISTS (SELECT 1 FROM #{staging_table} staged WHERE staged.account_id = docs.account_id " \
            "AND staged.metadata->>'source' = docs.metadata->>'source' AND staged.\"pageContent\" = docs.\"pageContent\")"
      connection.execute(sanitize(sql, a: @account_id))
    end

    def missing_target_vector_rows
      sql = "SELECT id, \"pageContent\" AS content, metadata->>'site' AS site FROM #{staging_table} " \
            "WHERE account_id = :a AND embedding_1024 IS NULL ORDER BY site, id"
      connection.select_all(sanitize(sql, a: @account_id)).to_a
    end

    def update_staging_target_vector(id, vector)
      sql = "UPDATE #{staging_table} SET embedding_1024 = :vector::vector WHERE account_id = :a AND id = :id"
      connection.execute(sanitize(sql, vector: vector_literal(vector), a: @account_id, id: id))
    end

    def pause_target_backfill!(site)
      @run.update!(
        status: 'paused', paused_at: Time.current, pause_reason: 'out_of_credits',
        stage: 'paused', progress_at: Time.current, current_page: site.presence,
        pending_pages: 0, pending_chunks: missing_target_vector_rows.length
      )
      Rails.logger.info("[Ai::RagIndexer] account=#{@account_id} paused waiting for 1024-vector backfill credits")
      false
    end

    def save_embedding_batch(task, batch, data, start, response)
      usage = usage_for(task)
      tokens = embedding_tokens(response, batch)
      result = nil
      connection.transaction do
        batch.each_with_index do |content, index|
          vector = normalize_embedding(data[index]['embedding'])
          raise "Embedding batch item #{index} failed" unless vector.is_a?(Array) && vector.any?

          chunk_metadata = task.chunk_metadata[start + index].to_h.compact_blank.stringify_keys
          doc = { page_content: content, metadata: { 'source' => task.url, 'site' => task.site }.merge(chunk_metadata) }
          insert_row(doc, vector)
        end
        task.update!(chunks_embedded: start + batch.length,
                     input_tokens: task.input_tokens.to_i + tokens)
        result = AiTools::RagReindexQuota.record_tokens!(
          account_id: @account_id, tokens: tokens, usage: usage, embedding_calls: 1,
          provider_cost_usd: response.dig('usage', 'cost')
        )
        @run.update!(
          embedding_tokens: @run.embedding_tokens.to_i + tokens,
          embedding_credits_charged: @run.embedding_credits_charged.to_i + result[:charged].to_i
        )
      end
      result
    end

    def record_contextual_usage!(task)
      payload = task.payload.to_h
      return true if payload['contextual_tokens_charged'] || payload['contextual_tokens'].to_i.zero?

      result = nil
      ActiveRecord::Base.transaction do
        tokens = payload['contextual_tokens'].to_i
        result = AiTools::RagReindexQuota.record_tokens!(
          account_id: @account_id, tokens: tokens, usage: usage_for(task), embedding_calls: 0,
          provider_cost_usd: payload['contextual_cost'].to_f
        )
        task.update!(
          input_tokens: task.input_tokens.to_i + tokens,
          payload: payload.merge('contextual_tokens_charged' => true)
        )
        @run.update!(
          embedding_tokens: @run.embedding_tokens.to_i + tokens,
          embedding_credits_charged: @run.embedding_credits_charged.to_i + result[:charged].to_i
        )
      end
      result[:ok]
    end

    def complete_page(task)
      return false unless settle_pending_credits!(task)

      task.update!(status: 'success')
      true
    end

    def settle_pending_credits!(task)
      result = AiTools::RagReindexQuota.settle!(@account_id)
      if result[:ok]
        @run.update!(embedding_credits_charged: @run.embedding_credits_charged.to_i + result[:charged].to_i) if result[:charged].to_i.positive?
        return true
      end

      pause_run!(task)
      false
    end

    def pause_run!(task)
      paused_tasks = @run.reindex_pages.unfinished
      @run.update!(
        status: 'paused', paused_at: Time.current, pause_reason: 'out_of_credits',
        stage: 'paused', progress_at: Time.current, current_page: task&.url,
        pending_pages: paused_tasks.count,
        pending_chunks: paused_tasks.sum { |row| [row.chunk_count.to_i - row.chunks_embedded.to_i, 0].max }
      )
      Rails.logger.info("[Ai::RagIndexer] account=#{@account_id} paused waiting for credits")
      false
    end

    def create_page_tasks!(plans)
      plans.each do |plan|
        record = plan[:record]
        @run.reindex_pages.create!(
          account_id: @account_id,
          hub_config_id: hub_config_id_for(record[:site]),
          url: record[:url], site: record[:site], content_hash: record[:hash],
          chunk_count: record[:chunks].length,
          status: plan[:unchanged] ? 'reused' : 'pending',
          payload: { 'chunks' => record[:chunks], 'chunk_metadata' => record[:chunk_metadata],
                     'contextual_tokens' => record[:contextual_tokens], 'contextual_cost' => record[:contextual_cost] }
        )
      end
    end

    def hub_config_id_for(site)
      @hub_config_ids ||= AiToolsRagSource.where(account_id: @account_id).to_h do |row|
        [hub_config_source_key(row), row.id]
      end
      @hub_config_ids[site.to_s] || paginated_hub_config_id(site)
    end

    def hub_config_source_key(row)
      config = row.value.presence || row.default_value
      config['source_key'].presence || config['url'].presence || "file://#{row.id}"
    end

    def paginated_hub_config_id(site)
      @hub_config_ids.find { |key, _id| site.to_s.start_with?("#{key}#page=") }&.last
    end

    def usage_for(task)
      AiToolsRagReindexUsage.find_by!(account_id: @account_id, hub_config_id: task.hub_config_id, run_id: @run.id)
    end

    def embedding_tokens(response, batch)
      usage = response['usage'] || {}
      tokens = (usage['prompt_tokens'] || usage['total_tokens']).to_i
      return tokens if tokens.positive?

      batch.sum { |content| (content.to_s.length / 4.0).ceil }
    end

    def update_ledger_from_tasks
      records = @run.reindex_pages.map do |task|
        { url: task.url, site: task.site, hash: task.content_hash, chunks: Array.new(task.chunk_count) }
      end
      update_ledger(records, Array(@run.removed_urls))
    end

    def staging_exists?
      connection.table_exists?(staging_table)
    end

    def connection
      @connection ||= ActiveRecord::Base.connection
    end

    def sanitize(sql, binds = {})
      binds.empty? ? sql : AiToolsRagRun.sanitize_sql_array([sql, binds])
    end

    # Throttled progress write for the live RAG panel. Progress must never take
    # down an index run, so failures are logged and swallowed.
    def update_progress(stage, force: false, **fields)
      return unless @run

      now = Time.current
      return if !force && @last_progress_at && now - @last_progress_at < PROGRESS_INTERVAL

      @last_progress_at = now
      assignments = ['stage = :stage', 'progress_at = now()']
      binds = { id: @run.id, account_id: @account_id, stage: stage }
      fields.each do |key, value|
        if value.nil?
          assignments << "#{key} = NULL"
        else
          assignments << "#{key} = :#{key}"
          binds[key] = value
        end
      end
      sql = "UPDATE ai_tools_rag_index_runs SET #{assignments.join(', ')} WHERE id = :id AND account_id = :account_id"
      connection.execute(sanitize(sql, binds))
    rescue StandardError => e
      Rails.logger.warn("[Ai::RagIndexer] progress update failed: #{e.message}")
    end

    def embedder
      @embedder ||= LlmClients.for(@cfg, 'embedding', account_id: @account_id)
    end

    def enabled_sites
      Array(@cfg[:reindex_sites] || @cfg[:sites]).select do |source|
        source_type(source) != 'file' && public_host?(source['url'])
      end
    end

    def source_type(source)
      type = source['source_type'].to_s
      AiToolsRagSource::SOURCE_TYPES.include?(type) ? type : 'website'
    end

    def source_key(source)
      source['source_key'].presence || source['url'].to_s
    end

    def crawlable_sources
      live_ids = AiToolsRagSource.where(account_id: @account_id).pluck(:id)
      enabled_sites.filter_map do |source|
        next unless source['id'].present? && live_ids.include?(source['id'])

        { hub_config_id: source['id'], source_key: source_key(source) }
      end
    end

    # ---- Staging ------------------------------------------------------------

    def staging_table
      "ai_tools_rag_reindex_staging_account_#{@account_id}"
    end

    def prepare_staging
      connection.execute("DROP TABLE IF EXISTS #{staging_table}")
      connection.execute("CREATE TABLE #{staging_table} (LIKE ai_tools_docs INCLUDING ALL)")
      connection.execute("ALTER TABLE #{staging_table} ALTER COLUMN account_id SET DEFAULT #{@account_id}")
      connection.execute("ALTER TABLE #{staging_table} ADD CONSTRAINT #{staging_table}_account_check CHECK (account_id = #{@account_id})")
    end

    def swap
      migrate_embeddings = embedding_migration_pending?
      verify_migration_digest!
      preserved_keys = current_preserved_source_keys
      connection.transaction do
        delete_docs_for_swap(preserved_keys, migrate_embeddings)
        connection.execute("INSERT INTO ai_tools_docs SELECT * FROM #{staging_table} WHERE account_id = #{@account_id}")
        if migrate_embeddings
          Ai::RagEmbeddingIndex.mark_migrated!(
            @account_id, @rag['embeddingModel'], model_providers: @cfg[:model_providers]
          )
        end
        connection.execute("DROP TABLE #{staging_table}")
      end
    end

    def delete_docs_for_swap(preserved_keys, migrate_embeddings)
      if migrate_embeddings && preserved_keys.any?
        delete_migrated_docs(preserved_keys)
      elsif preserved_keys.any?
        quoted = preserved_keys.map { |key| connection.quote(key) }.join(', ')
        connection.execute(
          "DELETE FROM ai_tools_docs WHERE account_id = #{@account_id} " \
          "AND COALESCE(metadata->>'site', '') NOT IN (#{quoted})"
        )
      else
        connection.execute("DELETE FROM ai_tools_docs WHERE account_id = #{@account_id}")
      end
    end

    def delete_migrated_docs(preserved_keys)
      quoted = preserved_keys.map { |key| connection.quote(key) }.join(', ')
      connection.execute(
        "DELETE FROM ai_tools_docs docs WHERE docs.account_id = #{@account_id} " \
        "AND (COALESCE(docs.metadata->>'site', '') NOT IN (#{quoted}) OR EXISTS (" \
        "SELECT 1 FROM #{staging_table} staged WHERE staged.account_id = docs.account_id " \
        "AND staged.metadata->>'source' = docs.metadata->>'source' " \
        "AND staged.\"pageContent\" = docs.\"pageContent\"))"
      )
    end

    # Re-read source keys at swap time so a file uploaded, a source deactivated, or a source
    # frozen while this run is crawling is not deleted by the website/URL index swap.
    def current_preserved_source_keys
      crawled_sites = Array(@crawl_summary).map { |row| (row[:site] || row['site']).to_s }.compact_blank
      keys = AiToolsRagSource.where(account_id: @account_id).filter_map do |row|
        config = row.value.presence || row.default_value
        type = config['source_type'].presence || 'website'
        next unless !row.is_active || type == 'file' || config['enabled'] == false || config['reindex_enabled'] == false

        config['source_key'].presence || config['url'].presence || "file://#{row.id}"
      end
      expand_preserved_keys((keys - crawled_sites).uniq)
    end

    # File sources are indexed per page (`file://uuid#page=N`), while source configs
    # only store the base key (`file://uuid`). Expand base keys to their page keys so
    # website swaps and removed-page cleanup never delete a local file's index.
    def expand_preserved_keys(keys)
      live_file_keys = AiToolsRagSource.where(account_id: @account_id).filter_map do |row|
        config = row.value.presence || row.default_value
        next unless config['source_type'] == 'file'

        config['source_key'].presence || "file://#{row.id}"
      end
      keys = (Array(keys).compact.map(&:to_s) + live_file_keys).uniq
      page_keys = connection.select_values(
        sanitize("SELECT url FROM ai_tools_rag_pages WHERE account_id = :a AND url LIKE 'file://%#page=%'", a: @account_id)
      )
      (keys + page_keys.select { |url| keys.any? { |key| url.start_with?("#{key}#page=") } }).uniq
    end

    def preserved_url?(url, keys)
      keys.any? { |key| url == key || url.start_with?("#{key}#page=") }
    end

    def clear_qa_cache
      connection.execute("DELETE FROM ai_tools_qa_cache WHERE account_id = #{@account_id}")
    end

    # ---- Crawl --------------------------------------------------------------

    def crawl_sites
      sites = enabled_sites
      if sites.empty?
        return [] if embedding_migration_pending?

        raise 'No enabled website or URL sources - add one in Settings > RAG'
      end

      pages = []
      @crawl_summary = []
      @started_at = Time.current
      total_discovered = 0
      total_crawled = 0

      sites.each do |source|
        case source_type(source)
        when 'url'
          page = url_source_page(source)
          pages << page
          total_discovered += 1
          total_crawled += 1
          @crawl_summary << { site: page[:site], crawled: 1, skipped: 0, discovered: 1 }
          update_progress('crawling', pages_total: total_discovered, pages_done: total_crawled,
                                     current_site: page[:site], current_page: page[:url])
        else
          crawled, skipped, discovered = crawl_website(source, pages, total_discovered, total_crawled)
          total_discovered += discovered
          total_crawled += crawled
          @crawl_summary << { site: source_key(source), crawled: crawled, skipped: skipped, discovered: discovered }
          raise "Crawl of #{source['url']} returned no pages - aborting so the live index is kept" if crawled.zero?
        end
      end
      pages
    end

    # Crawls one website source and appends its pages to `pages`.
    def crawl_website(source, pages, discovered_before, crawled_before)
      root = parse_url(source['url'])
      raise "Invalid site URL: #{source['url']}" unless root

      host = bare(root[:host])
      prefix = root[:pathname].sub(%r{/+\z}, '')
      exclude = Array(source['exclude']).map(&:to_s)
      max_pages = source['maxPages'].to_i.positive? ? source['maxPages'].to_i : DEFAULT_MAX_PAGES
      selector = source['selector'].presence || 'main'
      site_key = source_key(source)

      seen = {}
      queue = [root[:url]]
      seen[key_of(root)] = true
      sitemap_seed(queue, seen, root, exclude, prefix, host)

      crawled = 0
      skipped = 0
      until queue.empty? || crawled >= max_pages
        batch = queue.shift([CRAWL_CONCURRENCY * 2, max_pages - crawled].min)
        fetch_batch(batch).each do |url, r|
          if r[:status] != 200 || !r[:type].to_s.match?(/html/i) || crawled >= max_pages
            skipped += 1
            next
          end
          crawled += 1
          enqueue_links(r[:body], url, seen, queue, exclude, prefix, host)
          html = r[:body].sub(/<head\b[\s\S]*?<\/head>/i, '').gsub(/<!--[\s\S]*?-->/m, '')
                     .gsub(%r{<(script|style|svg|noscript|iframe|template)\b[\s\S]*?</\1>}i, '')
          pages << { site: site_key, url: url, selector: selector, html: html, media_html: r[:body] }
          update_progress('crawling', pages_total: discovered_before + seen.size,
                                     pages_done: crawled_before + crawled,
                                     current_site: site_key, current_page: url)
        end
      end

      [crawled, skipped, seen.size]
    end

    def url_source_page(source)
      url = source['url'].to_s
      media_kind = media_kind_for_url(url)
      if media_kind && Ai::RagMediaSettings.enabled_for?(@account_id, media_kind)
        media_text = media_reader(Ai::RagMediaSettings.settings_for(@account_id))
                      .describe_url(url: url, kind: media_kind)
        return { site: source_key(source), url: url, selector: source['selector'], text: media_text } if media_text.present?
      end

      response = get(url)
      raise "URL source #{url} returned HTTP #{response[:status]}" unless response[:status] == 200

      type = response[:type].to_s.downcase
      if binary_content_type?(type, response[:body])
        raise "Only text-based documents are supported (got #{type.presence || 'binary data'}) for #{url}"
      end

      html = html_content_type?(type) || response[:body].to_s.match?(/<html\b|<body\b/i)
      text = html ? extract_text(response[:body], source['selector'], structured: @chunk_strategy == 'structured') : response[:body]
      text = text.to_s.encode('UTF-8', invalid: :replace, undef: :replace, replace: '').strip
      raise "URL source #{url} has no readable text" if text.empty?

      { site: source_key(source), url: url, selector: source['selector'], text: text,
        media_html: html ? response[:body] : nil }
    end

    def html_content_type?(type)
      type.include?('html')
    end

    # Images and binary office/PDF archives are rejected; text/plain, markdown,
    # csv, json, xml, yaml and HTML are accepted. Unknown types are treated as
    # binary only when they contain NUL bytes or invalid UTF-8.
    def binary_content_type?(type, body)
      return true if body.to_s.include?("\x00")
      return true if type.start_with?('image/', 'audio/', 'video/', 'font/')
      return true if type.match?(%r{application/(pdf|zip|x-zip|msword|vnd\.)}i)
      return false if type.start_with?('text/')
      return false if type.match?(%r{application/(json|xml|x-yaml|yaml)}i)

      bytes = body.to_s
      !bytes.dup.force_encoding('UTF-8').valid_encoding?
    end

    # Fetches a batch of URLs across a small thread pool. Parsing and queue
    # mutation stay on the calling thread, so only the HTTP results need a lock.
    def fetch_batch(urls)
      return [] if urls.empty?

      queue = Queue.new
      urls.each { |url| queue << url }
      results = []
      mutex = Mutex.new
      threads = Array.new([CRAWL_CONCURRENCY, urls.length].min) do
        Thread.new do
          loop do
            url = begin
              queue.pop(true)
            rescue ThreadError
              break
            end
            result = get(url)
            mutex.synchronize { results << [url, result] }
          end
        end
      end
      threads.each(&:join)
      results
    end

    def sitemap_seed(queue, seen, root, exclude, prefix, host)
      sm_queue = %w[/sitemap.xml /sitemap_index.xml /wp-sitemap.xml].map { |p| "#{root[:origin]}#{p}" }
      robots = get("#{root[:origin]}/robots.txt")
      robots[:body].to_s.scan(/^\s*sitemap:\s*(\S+)/i) { |m| sm_queue << m[0] } if robots[:status] == 200
      sm_seen = {}
      until sm_queue.empty? || sm_seen.size >= MAX_SITEMAPS
        sm = sm_queue.shift
        next if sm_seen[sm]

        sm_seen[sm] = true
        r = get(sm)
        next unless r[:status] == 200

        r[:body].to_s.scan(/<loc>\s*(?:<!\[CDATA\[)?\s*([^<\]\s]+)/i) do |m|
          loc = m[0].gsub(/&amp;/, '&')
          if loc.match?(/\.xml(\.gz)?(\?|$)/i)
            sm_queue << loc
          else
            enqueue(loc, sm, seen, queue, exclude, prefix, host)
          end
        end
      end
    end

    def enqueue_links(html, base, seen, queue, exclude, prefix, host)
      html.scan(/<a\b[^>]*?\bhref\s*=\s*["']([^"'#][^"']*)["']/i) { |m| enqueue(m[0], base, seen, queue, exclude, prefix, host) }
    end

    def enqueue(href, base, seen, queue, exclude, prefix, host)
      u = norm(href, base, exclude, prefix, host)
      return unless u
      return if seen[key_of(u)]

      seen[key_of(u)] = true
      queue << u[:url]
    end

    def norm(href, base, exclude, prefix, host)
      u = resolve_url(href, base)
      return nil unless u
      return nil unless bare(u[:host]) == host

      p = u[:pathname]
      return nil if prefix.present? && p != prefix && !p.start_with?("#{prefix}/")
      return nil if SKIP_EXT.match?(p) || SKIP_PATH.match?(p)
      return nil if exclude.any? { |x| u[:url].include?(x) }

      u
    end


    # ---- HTTP / URL helpers -------------------------------------------------

    def get(url)
      cur = url
      5.times do
        return { status: 0, type: '', body: '' } unless public_host?(cur)

        response = http_get(cur)
        return { status: 0, type: '', body: '' } unless response

        loc = response['location']
        if [301, 302, 303, 307, 308].include?(response.code.to_i) && loc
          cur = resolve_url(loc, cur)&.dig(:url) || loc
          next
        end
        return { status: response.code.to_i, type: response['content-type'].to_s, body: response.body.to_s }
      end
      { status: 0, type: '', body: '' }
    rescue StandardError
      { status: 0, type: '', body: '' }
    end

    def http_get(url)
      uri = URI.parse(url)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = 5
      http.read_timeout = TIMEOUT_MS
      request = Net::HTTP::Get.new(uri.request_uri, 'User-Agent' => UA,
                                                    'Accept' => 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8')
      http.request(request)
    rescue StandardError
      nil
    end

    def public_host?(raw)
      m = %r{^https?://([^/?#:@]+)(:\d+)?(/|$|\?|#)}i.match(raw.to_s.strip)
      return false unless m

      h = m[1].downcase.delete_suffix('.')
      h.include?('.') && h !~ /^[0-9.x]+$/i && h !~ /\.(local|localhost|internal|lan|home|corp|docker)$/
    end

    def bare(host)
      host.to_s.downcase.sub(/^www\./, '')
    end

    def key_of(u)
      bare(u[:host]) + u[:pathname].sub(%r{/+\z}, '')
    end

    def norm_path(p)
      out = []
      (p || '/').split('/').each do |seg|
        if seg == '..'
          out.pop
        elsif seg != '.' && seg != ''
          out << seg
        end
      end
      "/#{out.join('/')}" + (/\/\.{0,2}$/.match?(p) && out.any? ? '/' : '')
    end

    def parse_url(abs)
      m = %r{^(https?)://([^/?#]+)([^?#]*)}i.match(abs.to_s.strip)
      return nil unless m

      host = m[2].downcase
      origin = "#{m[1].downcase}://#{host}"
      pathname = norm_path(m[3] || '/')
      { protocol: m[1].downcase, host: host, pathname: pathname, origin: origin, url: origin + pathname }
    end

    def resolve_url(href, base)
      href = href.to_s.strip.gsub(/&amp;/, '&')
      return parse_url(href) if href.match?(/^[a-z][a-z0-9+.-]*:/i)

      b = base && parse_url(base)
      return nil unless b

      return parse_url("#{b[:protocol]}#{href}") if href.start_with?('//')

      path = href.split(/[?#]/)[0]
      return parse_url("#{b[:origin]}#{path}") if path.start_with?('/')
      return parse_url(b[:url]) if path.empty?

      parse_url("#{b[:origin]}#{b[:pathname].sub(%r{[^/]*\z}, '')}#{path}")
    end


    # ---- Extract / chunk / embed -------------------------------------------

    def build_page_records(pages)
      model = @rag['embeddingModel'].to_s
      image_settings = Ai::RagImageSettings.settings_for(@account_id)
      media_settings = Ai::RagMediaSettings.settings_for(@account_id)
      reader = image_reader(image_settings)
      media_reader = media_reader(media_settings)
      pages.map do |page|
        update_progress('crawling', current_page: page[:url], current_site: page[:site])
        structured = @chunk_strategy == 'structured'
        text = page.key?(:text) ? page[:text].to_s : extract_text(page[:html], page[:selector], structured: structured)
        text = text.to_s.gsub(/\n{3,}/, "\n\n").strip
        text = add_image_text(text, page, image_settings, reader)
        text = add_media_text(text, page, media_settings, media_reader)
        title = page[:title].presence || page_title(page[:html])
        contextual = if @contextual_retrieval_enabled && text.length >= MIN_CHUNK_CHARS
                       contextual_page_context(title, text)
                     else
                       {}
                     end
        chunk_records = if text.length >= MIN_CHUNK_CHARS && structured
                          structured_chunks(text, title: title)
                        elsif text.length >= MIN_CHUNK_CHARS
                          chunk(text).map { |content| { content: content, title: title, section_path: nil } }
                        else
                          []
                        end
        chunk_records.each do |record|
          prefix = ["Page context: #{contextual[:context]}", ("Section: #{record[:section_path]}" if record[:section_path].present?)]
                   .compact_blank.join("\n")
          record[:content] = "#{prefix}\n\n#{record[:content]}" if prefix.present?
        end
        chunks = chunk_records.map { |record| record[:content] }
        {
          url: page[:url],
          site: page[:site],
          title: title,
          text: text,
          chunks: chunks,
          chunk_metadata: chunk_records.map { |record| record.slice(:title, :section_path) },
          contextual_tokens: contextual[:tokens].to_i,
          contextual_cost: contextual[:cost].to_f,
          hash: content_hash(text, model, image_settings, media_settings, title)
        }
      end
    end

    # Includes chunker + embedding model + image settings in the hash, so changing any of them
    # forces a re-embed instead of reusing embeddings that no longer match.
    def content_hash(text, model, image_settings, media_settings = nil, title = nil)
      Digest::SHA256.hexdigest([text, @chunk_size, @chunk_overlap, CHUNKER_VERSION, @chunk_strategy, model,
                                @rag['embeddingDimensions'], Ai::RagEmbeddingIndex.provider_digest(@cfg[:model_providers]),
                                title, contextual_signature,
                                image_signature(image_settings),
                                media_signature(media_settings || {})].join("\u0000"))
    end

    def image_reader(settings)
      Ai::RagImageReader.new(cfg: @cfg, account_id: @account_id, settings: settings)
    end

    def image_signature(settings)
      return 'off' unless settings['enabled']

      [settings['mode'], vision_model, settings['prompt'],
       settings['max_images_per_page'], settings['include_alt_text']].join(':')
    end

    def vision_model
      @vision_model ||= Ai::RagImageSettings.model_for(@account_id)
    end

    def media_reader(settings)
      Ai::RagMediaReader.new(cfg: @cfg, account_id: @account_id, settings: settings)
    end

    def media_signature(settings)
      return 'off' unless settings['video_enabled'] || settings['audio_enabled']

      [settings['video_enabled'], settings['audio_enabled'], settings['max_media_per_page'],
       settings['max_media_bytes'], media_model].join(':')
    end

    def media_model
      @media_model ||= Ai::RagMediaSettings.model_for(@account_id)
    end

    def add_image_text(text, page, settings, reader)
      return text unless settings['enabled'] && settings['mode'] != 'off' && page.key?(:html)

      descriptions = []
      extract_image_refs(page[:html], page[:url], settings['max_images_per_page'].to_i).each do |ref|
        description = reader.describe(url: ref[:url], alt: ref[:alt], title: ref[:title])
        descriptions << description if description.present?
      end
      return text if descriptions.empty?

      "#{text}\n\n#{descriptions.join("\n")}"
    end

    def add_media_text(text, page, settings, reader)
      return text unless settings['video_enabled'] || settings['audio_enabled']

      html = page[:media_html] || page[:html]
      return text unless html.present?

      descriptions = extract_media_refs(html, page[:url], settings['max_media_per_page'].to_i).filter_map do |ref|
        next unless reader.enabled?(ref[:kind])

        result = reader.describe_url(url: ref[:url], kind: ref[:kind], title: ref[:title])
        "#{ref[:kind].capitalize}: #{result}" if result.present?
      end
      return text if descriptions.empty?

      [text, descriptions.join("\n")].join("\n\n")
    end

    def extract_media_refs(html, base_url, limit)
      doc = Nokogiri::HTML(html)
      refs = []
      add_ref = lambda do |url, kind, title = nil|
        resolved = url.to_s.start_with?('http') ? url.to_s : resolve_url(url, base_url)&.dig(:url)
        return if resolved.blank? || refs.any? { |ref| ref[:url] == resolved }
        return if url.to_s.start_with?('data:')

        refs << { url: resolved, kind: kind, title: title } if refs.length < limit
      end

      doc.css('video').each do |node|
        src = node['src'].presence || node.at_css('source')&.[]('src')
        add_ref.call(src, 'video', node['title'].presence || node['aria-label'])
      end
      doc.css('audio').each do |node|
        src = node['src'].presence || node.at_css('source')&.[]('src')
        add_ref.call(src, 'audio', node['title'].presence || node['aria-label'])
      end
      doc.css('iframe[src], a[href]').each do |node|
        next if refs.length >= limit

        url = node['src'].presence || node['href']
        kind = media_kind_for_url(url)
        add_ref.call(url, kind, node['title'].presence || node.text.to_s.strip.presence) if kind
      end
      refs
    end

    def media_kind_for_url(url)
      value = url.to_s
      return nil if value.blank?

      host = URI.parse(value).host.to_s.downcase
      return 'video' if host.in?(%w[youtube.com www.youtube.com m.youtube.com youtu.be youtube-nocookie.com www.youtube-nocookie.com])
      return 'video' if host.in?(%w[vimeo.com www.vimeo.com player.vimeo.com])
      return 'video' if value.match?(/\.(mp4|m4v|mov|webm|avi)(?:[?#]|$)/i)
      return 'audio' if value.match?(/\.(mp3|wav|m4a|aac|ogg|flac)(?:[?#]|$)/i)

      nil
    rescue URI::InvalidURIError
      nil
    end

    def extract_image_refs(html, base_url, limit)
      doc = Nokogiri::HTML(html)
      refs = []
      doc.css('img').each do |img|
        break if refs.length >= limit

        url = image_source(img, base_url)
        next if url.blank? || refs.any? { |ref| ref[:url] == url }

        refs << { url: url, alt: img['alt'], title: img['title'] }
      end
      refs
    end

    # Next.js/SiteGiant image tags often have only `srcSet` (and lazy-loaded
    # images use `data-src`), so checking `src` alone finds no images at all.
    def image_source(img, base_url)
      candidates = [img['srcset'], img['srcSet'], img['data-srcset'], img['data-src'],
                    img['data-lazy-src'], img['data-original'], img['data-lazy-srcset'], img['src']]
      candidates.compact.each do |value|
        raw = value.to_s.strip
        next if raw.empty? || raw.start_with?('data:')

        src = raw.split(',').first.to_s.strip.split(/\s+/).first
        next if src.blank?

        url = image_url(src, base_url)
        return url if url.present?
      end
      nil
    end

    # Image URLs must keep their query string (Next.js image proxies use it to
    # identify the source image); `resolve_url` intentionally drops queries for crawl URLs.
    def image_url(src, base_url)
      URI.join(base_url, src.gsub(/&amp;/, '&')).to_s
    rescue URI::Error
      resolve_url(src, base_url)&.dig(:url)
    end

    def load_ledger
      sql = 'SELECT url, content_hash, chunk_count FROM ai_tools_rag_pages WHERE account_id = :a'
      connection.select_all(sanitize(sql, a: @account_id)).to_h do |row|
        [row['url'], { hash: row['content_hash'], chunks: row['chunk_count'].to_i }]
      end
    end

    def existing_chunk_counts
      sql = "SELECT metadata->>'source' AS url, count(*) AS n FROM ai_tools_docs WHERE account_id = :a GROUP BY 1"
      connection.select_all(sanitize(sql, a: @account_id)).to_h { |row| [row['url'], row['n'].to_i] }
    end

    def unchanged_page?(rec, ledger, existing)
      entry = ledger[rec[:url]]
      entry && entry[:hash] == rec[:hash] &&
        entry[:chunks] == rec[:chunks].length &&
        (rec[:chunks].empty? || existing[rec[:url]].to_i == entry[:chunks])
    end

    def build_docs(plans)
      docs = []
      reused = 0
      plans.each do |plan|
        rec = plan[:record]
        if plan[:unchanged]
          reused += copy_chunks(rec[:url])
        else
          docs.concat(docs_for_record(rec))
        end
      end
      [docs, reused]
    end

    def copy_chunks(url)
      sql = "INSERT INTO #{staging_table} (account_id, \"pageContent\", metadata, embedding, embedding_1024) " \
            "SELECT account_id, \"pageContent\", metadata, embedding, embedding_1024 FROM ai_tools_docs " \
            "WHERE account_id = :a AND metadata->>'source' = :url"
      result = connection.execute(sanitize(sql, a: @account_id, url: url))
      result.respond_to?(:cmd_tuples) ? result.cmd_tuples : 0
    end

    def update_ledger(records, removed_urls)
      sql = <<~SQL.squish
        INSERT INTO ai_tools_rag_pages (account_id, url, site, content_hash, chunk_count, updated_at)
        VALUES (:a, :url, :site, :hash, :chunks, now())
        ON CONFLICT (account_id, url) DO UPDATE
          SET site = EXCLUDED.site, content_hash = EXCLUDED.content_hash,
              chunk_count = EXCLUDED.chunk_count, updated_at = now()
      SQL
      records.each do |rec|
        connection.execute(sanitize(sql, a: @account_id, url: rec[:url], site: rec[:site],
                                         hash: rec[:hash], chunks: rec[:chunks].length))
      end
      removed_urls.each do |url|
        connection.execute(sanitize('DELETE FROM ai_tools_rag_pages WHERE account_id = :a AND url = :url',
                                    a: @account_id, url: url))
      end
    end

    def extract_text(html, selector, structured: false)
      doc = Nokogiri::HTML(html)
      doc.css('script, style, noscript, iframe, svg, form').remove
      node = selector.present? ? doc.at_css(selector) : nil
      if structured
        doc.css('header, footer, nav, aside').remove unless node
        root = node || doc.at_css('body')
        blocks = root&.css('h1, h2, h3, h4, h5, h6, p, li, dt, dd, blockquote').to_a
        return blocks.map do |block|
          content = block.text.to_s.squish
          next if content.blank?

          heading = /\Ah([1-6])\z/i.match(block.name)
          heading ? "#{('#' * heading[1].to_i)} #{content}" : content
        end.compact.join("\n\n").presence || root&.text.to_s.strip
      end
      text = node&.text
      return text.strip if text.present?

      doc.css('header, footer, nav, aside').remove
      doc.at_css('body')&.text.to_s.strip
    end

    def structured_chunks(text, title: nil)
      paragraphs = text.to_s.split(/\n\s*\n+/).map(&:strip).reject(&:blank?)
      sections = []
      units = []
      paragraphs.each_with_index do |paragraph, index|
        if (heading = /\A(\#{1,6})\s+(.+)\z/.match(paragraph))
          level = heading[1].length
          sections[level - 1] = heading[2].strip
          sections.slice!(level, sections.length)
          next
        end

        if paragraph.match?(/\A(?:Q|Question)\s*[:.)-]/i) && paragraphs[index + 1].present? &&
           paragraphs[index + 1].match?(/\A(?:A|Answer)\s*[:.)-]/i)
          units << { content: [paragraph, paragraphs[index + 1]].join("\n\n"),
                     section_path: sections.compact.join(' > ') }
          next
        end
        next if paragraph.match?(/\A(?:A|Answer)\s*[:.)-]/i) && paragraphs[index - 1].to_s.match?(/\A(?:Q|Question)\s*[:.)-]/i)

        units << { content: paragraph, section_path: sections.compact.join(' > ') }
      end

      output = []
      current = []
      current_length = 0
      current_section_path = nil
      flush = lambda do
        if current.any?
          output << { content: current.join("\n\n"), title: title, section_path: current_section_path.presence }
          current = []
          current_length = 0
        end
      end
      units.each do |unit|
        if current.any? && unit[:section_path] != current_section_path
          flush.call
        end
        current_section_path = unit[:section_path]
        pieces = unit[:content].length > @chunk_size ? chunk(unit[:content]) : [unit[:content]]
        pieces.each do |piece|
          if current.any? && current_length + piece.length + 2 > @chunk_size
            flush.call
          end
          current << piece
          current_length += piece.length + 2
        end
      end
      flush.call
      output
    end

    def page_title(html)
      return if html.blank?

      doc = Nokogiri::HTML(html)
      doc.at_css('title')&.text.to_s.squish.presence || doc.at_css('h1')&.text.to_s.squish.presence
    end

    def contextual_page_context(title, text)
      @context_cache ||= {}
      key = Digest::SHA256.hexdigest([title, text].join("\u0000"))
      @context_cache[key] ||= Ai::RagContextualizer.new(cfg: @cfg, account_id: @account_id).call(
        title: title.presence || 'Knowledge source', page_content: text
      ).symbolize_keys
    end

    def contextual_signature
      return 'off' unless @contextual_retrieval_enabled

      [@cfg[:model_providers].to_h.dig('contextual', 'model').presence || Ai::RagContextualizer::DEFAULT_MODEL,
       Ai::RagContextualizer::PROMPT_VERSION].join(':')
    end

    def docs_for_record(record)
      record[:chunks].each_with_index.map do |content, index|
        attributes = record.fetch(:chunk_metadata, [])[index].to_h.compact_blank.stringify_keys
        { page_content: content,
          metadata: { 'source' => record[:url], 'site' => record[:site] }.merge(attributes) }
      end
    end

    def chunk(text)
      words = text.split(/\s+/).reject(&:empty?)
      out = []
      cur = []
      len = 0
      size = @chunk_size
      overlap = @chunk_overlap
      words.each do |w|
        piece = w.length > size ? w.slice(0, size) : w
        if len + piece.length + 1 > size && cur.any?
          out << cur.join(' ')
          keep = []
          k = 0
          (cur.length - 1).downto(0) do |i|
            break unless k + cur[i].length + 1 <= overlap

            keep.unshift(cur[i])
            k += cur[i].length + 1
          end
          cur = keep
          len = k
        end
        cur << piece
        len += piece.length + 1
      end
      out << cur.join(' ') if cur.any?
      out
    end

    def embed_and_insert(docs)
      model = @rag['embeddingModel']
      embedded = 0
      docs.each_slice(EMBED_BATCH) do |batch|
        response = embedding_call(model, batch.map { |d| d[:page_content] })
        data = response['data']
        raise "Embedding batch failed (expected #{batch.length}, got #{Array(data).length})" unless data.is_a?(Array) && data.length == batch.length

        batch.each_with_index do |doc, i|
          vector = normalize_embedding(data[i]['embedding'])
          raise "Embedding batch item #{i} failed" unless vector.is_a?(Array) && vector.any?

          insert_row(doc, vector)
        end
        embedded += batch.length
        update_progress('embedding', chunks_embedded: embedded)
      end
    end

    def embed_vectors(docs)
      ensure_ai_enabled!
      model = @rag['embeddingModel']
      result = []
      total_tokens = 0
      docs.each_slice(EMBED_BATCH) do |batch|
        response = embedding_call(model, batch.map { |d| d[:page_content] })
        data = response['data']
        raise "Embedding batch failed (expected #{batch.length}, got #{Array(data).length})" unless data.is_a?(Array) && data.length == batch.length

        batch.each_with_index do |doc, i|
          vector = normalize_embedding(data[i]['embedding'])
          raise "Embedding batch item #{i} failed" unless vector.is_a?(Array) && vector.any?

          result << [doc, vector]
        end
        total_tokens += embedding_tokens(response, batch.map { |d| d[:page_content] })
      end
      [result, total_tokens]
    end

    def insert_row(doc, vector, table = staging_table)
      binds = { a: @account_id, content: doc[:page_content], metadata: doc[:metadata].to_json }
      if Ai::RagEmbeddingIndex.request_dimensions(@rag)
        sql = "INSERT INTO #{table} (account_id, \"pageContent\", metadata, embedding, embedding_1024) " \
              'VALUES (:a, :content, :metadata::jsonb, :legacy_vector::vector, :vector_1024::vector)'
        binds[:legacy_vector] = vector_literal(Ai::EmbeddingNormalizer.normalize(vector))
        binds[:vector_1024] = vector_literal(vector)
      else
        sql = "INSERT INTO #{table} (account_id, \"pageContent\", metadata, embedding) " \
              'VALUES (:a, :content, :metadata::jsonb, :legacy_vector::vector)'
        binds[:legacy_vector] = vector_literal(Ai::EmbeddingNormalizer.normalize(vector))
      end
      connection.execute(sanitize(sql, binds))
    end

    def embedding_call(model, input)
      dimensions = Ai::RagEmbeddingIndex.request_dimensions(@rag)
      return embedder.embeddings(model, input) unless dimensions

      embedder.embeddings(model, input, dimensions: dimensions)
    end

    def normalize_embedding(vector)
      Ai::RagEmbeddingIndex.normalize_for_config(vector, @rag)
    end

    def vector_literal(vector)
      "[#{vector.map { |x| x.is_a?(Numeric) ? x : 0 }.join(',')}]"
    end


    # ---- Stats / run logging / reporting -----------------------------------

    def index_stats
      sql = <<~SQL.squish
        SELECT
          (SELECT count(*) FROM ai_tools_docs WHERE account_id = :a) AS chunks,
          (SELECT count(DISTINCT metadata->>'source') FROM ai_tools_docs WHERE account_id = :a) AS pages,
          (SELECT jsonb_object_agg(site, jsonb_build_object('pages', p, 'chunks', c)) FROM (
             SELECT metadata->>'site' AS site, count(DISTINCT metadata->>'source') AS p, count(*) AS c
             FROM ai_tools_docs WHERE account_id = :a GROUP BY 1) s) AS per_site,
          (SELECT jsonb_agg(DISTINCT metadata->>'source') FROM ai_tools_docs WHERE account_id = :a) AS page_list,
          (SELECT page_list FROM ai_tools_rag_index_runs WHERE account_id = :a AND status = 'success' ORDER BY id DESC LIMIT 1) AS prev_pages
      SQL
      connection.select_one(sanitize(sql, a: @account_id))
    end

    def log_success(stats)
      sql = <<~SQL.squish
        UPDATE ai_tools_rag_index_runs
        SET status = 'success', finished_at = now(), error = NULL, stage = 'done', progress_at = now(),
            pages_total = :pages, pages_done = :pages, current_site = NULL, current_page = NULL,
            pages = :pages, chunks = :chunks, per_site = :per_site::jsonb, page_list = :page_list::jsonb
        WHERE id = :id AND account_id = :a
      SQL
      connection.execute(sanitize(sql, a: @account_id, id: @run.id, pages: stats['pages'].to_i, chunks: stats['chunks'].to_i,
                                       per_site: parse_json(stats['per_site']).to_json,
                                       page_list: parse_json(stats['page_list']).to_json))
    end

    def log_failure(error)
      sql = "UPDATE ai_tools_rag_index_runs SET status = 'failed', finished_at = now(), stage = 'failed', progress_at = now(), " \
            'error = :err WHERE id = :id AND account_id = :a'
      connection.execute(sanitize(sql, a: @account_id, id: @run.id, err: "#{error.class}: #{error.message}"[0, 2000]))
    rescue StandardError => e
      Rails.logger.error("[Ai::RagIndexer] could not log failure: #{e.message}")
    end

    def build_report(stats)
      per_site = parse_json(stats['per_site']) || {}
      cur = Array(parse_json(stats['page_list']))
      prev = parse_json(stats['prev_pages'])
      prev = Array(prev) if prev
      added = prev ? cur - prev : []
      removed = prev ? prev - cur : []

      lines = ["📚 **RAG index updated** — #{Time.current.strftime('%d %b %Y, %H:%M')} (MYT)", '']
      @crawl_summary.each do |c|
        idx = per_site[c[:site]] || {}
        lines << "🌐 #{c[:site]}"
        lines << "   #{idx['pages'].to_i} pages · #{idx['chunks'].to_i} chunks (crawled #{c[:crawled]}, skipped #{c[:skipped]}, links found #{c[:discovered]})"
      end
      total = "**Total:** #{stats['pages'].to_i} pages · #{stats['chunks'].to_i} chunks"
      total += prev ? " (+#{added.length} / -#{removed.length} pages vs last run)" : ' (first report)'
      lines << ''
      lines << total
      added.first(10).each { |u| lines << "  • #{u}" }
      lines.join("\n")
    end

    def post_report(text)
      report = @cfg[:report]
      return unless report.is_a?(Hash) && report['conversationId'].present?
      return unless report['chatwootAccountId'].to_i == @account_id

      chatwoot.send_message(report['chatwootAccountId'].to_i, report['conversationId'].to_i, text, private: false)
    rescue StandardError => e
      Rails.logger.warn("[Ai::RagIndexer] report post failed: #{e.message}")
    end

    def post_failure(error)
      report = @cfg[:report]
      return unless report.is_a?(Hash) && report['conversationId'].present?
      return unless report['chatwootAccountId'].to_i == @account_id

      text = [
        "❌ **RAG re-index FAILED** — #{Time.current.strftime('%d %b %Y, %H:%M')} (MYT)",
        '', "Error: #{error.message}", '',
        'The previous index is still live, so the bot keeps answering with the last good data.'
      ].join("\n")
      chatwoot.send_message(report['chatwootAccountId'].to_i, report['conversationId'].to_i, text, private: false)
    rescue StandardError => e
      Rails.logger.warn("[Ai::RagIndexer] failure alert post failed: #{e.message}")
    end

    def chatwoot
      @chatwoot ||= ChatwootClient.new(base_url: @cfg[:tenant][:chatwoot_base_url],
                                       bot_token: @cfg[:tenant][:bot_api_token],
                                       agent_token: @cfg[:tenant][:agent_api_token])
    end

    def parse_json(value)
      value.is_a?(String) ? JSON.parse(value) : value
    rescue JSON::ParserError
      nil
    end
  end
end

