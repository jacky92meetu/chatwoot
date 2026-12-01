require 'net/http'
require 'uri'
require 'json'
require 'nokogiri'

# Ports the n8n "RAG re-index" workflow: crawls the account's sites, extracts + chunks
# text, embeds it, then atomically swaps the live n8n_docs index for the account.
module Ai
  class RagIndexer
    TIMEOUT_MS = 20
    DEFAULT_MAX_PAGES = 300
    MAX_SITEMAPS = 50
    CHUNK_SIZE = 480
    CHUNK_OVERLAP = 80
    EMBED_BATCH = 64
    UA = 'Mozilla/5.0 (compatible; RAGCrawler/1.0)'
    SKIP_EXT = /\.(pdf|jpe?g|png|gif|webp|avif|svg|ico|bmp|css|js|mjs|json|xml|rss|atom|txt|csv|zip|rar|7z|gz|tar|mp4|m4v|mov|avi|webm|mp3|wav|ogg|docx?|xlsx?|pptx?|woff2?|ttf|otf|eot)$/i
    SKIP_PATH = %r{/(wp-admin|wp-json|wp-content|wp-includes|feed|cart|checkout|my-account)(/|$)|/(wp-login|xmlrpc)\.php$}i
    IMG_EXT = 'png|jpe?g|gif|webp|avif|svg|bmp|ico'
    IMG_URL_RE = %r{https?://[^\s\]"'<>\)\]]+\.(#{IMG_EXT})(\?[^\s\]"'<>\)\]]*)?}i

    def initialize(account, run)
      @account = account
      @run = run
      @account_id = account.id
      @cfg = HubConfig.load(@account_id)
      @rag = @cfg[:n8n_rag]
    end

    def perform
      prepare_staging
      pages = crawl_sites
      docs = chunk_pages(pages)
      raise 'No page content extracted - aborting so the live index is kept' if docs.empty?

      embed_and_insert(docs)
      swap
      clear_qa_cache
      stats = index_stats
      log_success(stats)
      post_report(build_report(stats))
    rescue StandardError => e
      log_failure(e)
      post_failure(e)
      raise
    end

    private

    def connection
      @connection ||= ActiveRecord::Base.connection
    end

    def sanitize(sql, binds = {})
      binds.empty? ? sql : N8nRagRun.sanitize_sql_array([sql, binds])
    end

    def openrouter
      @openrouter ||= OpenRouter.new(api_key: @cfg[:openrouter][:api_key],
                                     base_url: @cfg[:openrouter][:base_url])
    end

    def enabled_sites
      @cfg[:sites].select { |s| public_host?(s['url']) }
    end

    # ---- Staging ------------------------------------------------------------

    def staging_table
      "n8n_rag_reindex_staging_account_#{@account_id}"
    end

    def prepare_staging
      connection.execute("DROP TABLE IF EXISTS #{staging_table}")
      connection.execute("CREATE TABLE #{staging_table} (LIKE n8n_docs INCLUDING ALL)")
      connection.execute("ALTER TABLE #{staging_table} ALTER COLUMN account_id SET DEFAULT #{@account_id}")
      connection.execute("ALTER TABLE #{staging_table} ADD CONSTRAINT #{staging_table}_account_check CHECK (account_id = #{@account_id})")
    end

    def swap
      connection.transaction do
        connection.execute("DELETE FROM n8n_docs WHERE account_id = #{@account_id}")
        connection.execute("INSERT INTO n8n_docs SELECT * FROM #{staging_table} WHERE account_id = #{@account_id}")
        connection.execute("DROP TABLE #{staging_table}")
      end
    end

    def clear_qa_cache
      connection.execute("DELETE FROM n8n_qa_cache WHERE account_id = #{@account_id}")
    end

    # ---- Crawl --------------------------------------------------------------

    def crawl_sites
      sites = enabled_sites
      raise 'No enabled RAG sources with a public URL - add one in Settings > RAG' if sites.empty?

      pages = []
      @crawl_summary = []
      @started_at = Time.current

      sites.each do |site|
        root = parse_url(site['url'])
        raise "Invalid site URL: #{site['url']}" unless root

        host = bare(root[:host])
        prefix = root[:pathname].sub(%r{/+\z}, '')
        exclude = Array(site['exclude']).map(&:to_s)
        max_pages = site['maxPages'].to_i.positive? ? site['maxPages'].to_i : DEFAULT_MAX_PAGES
        selector = site['selector'].presence || 'main'

        seen = {}
        queue = [root[:url]]
        seen[key_of(root)] = true
        sitemap_seed(queue, seen, root, exclude, prefix, host)

        crawled = 0
        skipped = 0
        until queue.empty? || crawled >= max_pages
          url = queue.shift
          r = get(url)
          if r[:status] != 200 || !r[:type].to_s.match?(/html/i) || crawled >= max_pages
            skipped += 1
            next
          end
          crawled += 1
          enqueue_links(r[:body], url, seen, queue, exclude, prefix, host)
          html = r[:body].sub(/<head\b[\s\S]*?<\/head>/i, '').gsub(/<!--[\s\S]*?-->/m, '')
                         .gsub(%r{<(script|style|svg|noscript|iframe|template)\b[\s\S]*?</\1>}i, '')
          pages << { site: site['url'], url: url, selector: selector, html: html }
        end

        @crawl_summary << { site: site['url'], crawled: crawled, skipped: skipped, discovered: seen.size }
        raise "Crawl of #{site['url']} returned no pages - aborting so the live index is kept" if crawled.zero?
      end
      pages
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

    def chunk_pages(pages)
      skip_images = @rag['embeddingSkipImage'] == true
      docs = []
      pages.each do |page|
        text = extract_text(page[:html], page[:selector])
        text = text.to_s.gsub(/\n{3,}/, "\n\n").strip
        text = strip_images(text) if skip_images
        next if text.length < 40

        chunk(text).each do |piece|
          next if skip_images && piece.length < 300 && IMG_URL_RE.match?(piece)

          docs << { page_content: piece, metadata: { 'source' => page[:url], 'site' => page[:site] } }
        end
      end
      docs
    end

    def extract_text(html, selector)
      doc = Nokogiri::HTML(html)
      doc.css('script, style, noscript, iframe, svg, form').remove
      node = selector.present? ? doc.at_css(selector) : nil
      text = node&.text
      return text.strip if text.present?

      doc.css('header, footer, nav, aside').remove
      doc.at_css('body')&.text.to_s.strip
    end

    def strip_images(text)
      t = text.to_s
      t = t.gsub(/![^\n]*\([^)]*\)/, ' ')
      t = t.gsub(/data:image\/[a-zA-Z0-9.+-]+;base64,[A-Za-z0-9+\/=]+/, ' ')
      t.gsub(IMG_URL_RE, ' ')
    end

    def chunk(text)
      words = text.split(/\s+/).reject(&:empty?)
      out = []
      cur = []
      len = 0
      words.each do |w|
        piece = w.length > CHUNK_SIZE ? w.slice(0, CHUNK_SIZE) : w
        if len + piece.length + 1 > CHUNK_SIZE && cur.any?
          out << cur.join(' ')
          keep = []
          k = 0
          (cur.length - 1).downto(0) do |i|
            break unless k + cur[i].length + 1 <= CHUNK_OVERLAP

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
      docs.each_slice(EMBED_BATCH) do |batch|
        response = openrouter.embeddings(model, batch.map { |d| d[:page_content] })
        data = response['data']
        raise "Embedding batch failed (expected #{batch.length}, got #{Array(data).length})" unless data.is_a?(Array) && data.length == batch.length

        batch.each_with_index do |doc, i|
          vector = data[i]['embedding']
          raise "Embedding batch item #{i} failed" unless vector.is_a?(Array) && vector.any?

          insert_row(doc, vector)
        end
      end
    end

    def insert_row(doc, vector)
      sql = "INSERT INTO #{staging_table} (account_id, \"pageContent\", metadata, embedding) " \
            'VALUES (:a, :content, :metadata::jsonb, :vector::vector)'
      connection.execute(sanitize(sql, a: @account_id, content: doc[:page_content],
                                       metadata: doc[:metadata].to_json, vector: vector_literal(vector)))
    end

    def vector_literal(vector)
      "[#{vector.map { |x| x.is_a?(Numeric) ? x : 0 }.join(',')}]"
    end


    # ---- Stats / run logging / reporting -----------------------------------

    def index_stats
      sql = <<~SQL.squish
        SELECT
          (SELECT count(*) FROM n8n_docs WHERE account_id = :a) AS chunks,
          (SELECT count(DISTINCT metadata->>'source') FROM n8n_docs WHERE account_id = :a) AS pages,
          (SELECT jsonb_object_agg(site, jsonb_build_object('pages', p, 'chunks', c)) FROM (
             SELECT metadata->>'site' AS site, count(DISTINCT metadata->>'source') AS p, count(*) AS c
             FROM n8n_docs WHERE account_id = :a GROUP BY 1) s) AS per_site,
          (SELECT jsonb_agg(DISTINCT metadata->>'source') FROM n8n_docs WHERE account_id = :a) AS page_list,
          (SELECT page_list FROM n8n_rag_index_runs WHERE account_id = :a AND status = 'success' ORDER BY id DESC LIMIT 1) AS prev_pages
      SQL
      connection.select_one(sanitize(sql, a: @account_id))
    end

    def log_success(stats)
      sql = <<~SQL.squish
        UPDATE n8n_rag_index_runs
        SET status = 'success', finished_at = now(), error = NULL,
            pages = :pages, chunks = :chunks, per_site = :per_site::jsonb, page_list = :page_list::jsonb
        WHERE id = :id AND account_id = :a
      SQL
      connection.execute(sanitize(sql, a: @account_id, id: @run.id, pages: stats['pages'].to_i, chunks: stats['chunks'].to_i,
                                       per_site: parse_json(stats['per_site']).to_json,
                                       page_list: parse_json(stats['page_list']).to_json))
    end

    def log_failure(error)
      sql = "UPDATE n8n_rag_index_runs SET status = 'failed', finished_at = now(), error = :err WHERE id = :id AND account_id = :a"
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

