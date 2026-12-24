# Embeds an approved knowledge gap FAQ (skipped for URL fixes, which Ai::GapUrlIndexJob re-indexes), then replays the original question through the
# production routing (dry run, nothing is sent) to verify the AI can now answer it.
class Ai::GapFixIndexJob < ApplicationJob
  queue_as :low
  sidekiq_options timeout: 600

  def perform(query_id, index_faq = true)
    query = AiToolsAiUnansweredQuery.find_by(id: query_id)
    return unless query && query.fix_status == 'approved'
    return if skip_if_account_suspended(query.account_id)

    AiTools::RagReindexQuota.ensure_available!(
      query.account_id, message: 'Not enough AI credits to index this fix. Please top up AI credits and try again.'
    )
    index_faq_source(query) if index_faq
    record_verification(query, verify_with(query, index_faq))
  rescue StandardError => e
    Rails.logger.warn("[Ai::GapFixIndexJob] gap=#{query_id} #{e.class}: #{e.message}")
    record_verification(query, { 'passed' => false, 'error' => e.message.to_s.first(300) }) if query
  end

  private

  def index_faq_source(query)
    entry = AiToolsAiGapFaqEntry.find_by(id: query.ai_analysis.to_h['approved_entry_id'])
    raise 'The FAQ entry was not found' unless entry

    source = AiToolsRagSource.find_by(account_id: query.account_id, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME)
    raise 'The FAQ source was not found' unless source

    Ai::RagIndexer.index_entry(query.account, source, Ai::GapFaqWriter.entry_key(source, entry), entry.indexed_text)
  end

  # FAQ fixes are verified by retrieval alone (one embedding, no chat LLM call) unless the full replay is enabled in the gap settings.
  def verify_with(query, index_faq)
    return verify(query) if !index_faq || Ai::GapSettings.for(query.account_id)['fullVerify']

    verify_retrieval(query)
  end

  def verify_retrieval(query)
    cfg = Ai::HubConfig.load(query.account_id)
    rag = cfg[:ai_tools_rag] || {}
    source = AiToolsRagSource.find_by(account_id: query.account_id, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME)
    key = (source.value.presence || source.default_value).to_h['source_key'].to_s
    sources = if Ai::RagEmbeddingIndex.vector_search_compatible?(
      query.account_id, rag_settings: rag, model_providers: cfg[:model_providers]
    )
                client = Ai::LlmClients.for(cfg, 'embedding', account_id: query.account_id)
                dimensions = Ai::RagEmbeddingIndex.request_dimensions(rag)
                response = if dimensions
                             client.embeddings(rag['embeddingModel'], query.question, dimensions: dimensions)
                           else
                             client.embeddings(rag['embeddingModel'], query.question)
                           end
                vector = Ai::RagEmbeddingIndex.query_vector(
                  query.account_id, response.dig('data', 0, 'embedding'),
                  rag_settings: rag, model_providers: cfg[:model_providers]
                )
                top_sites(rag, query.account_id, vector)
              else
                Ai::KeywordSearch.search(
                  account_id: query.account_id, question: query.question,
                  table: rag['table'].presence || 'ai_tools_docs', limit: (rag['topK'] || 4).to_i
                ).map { |row| row['source'] }.compact
              end
    { 'passed' => key.present? && sources.any? { |site| site.start_with?(key) }, 'source' => 'retrieval', 'mode' => 'retrieval', 'top_sources' => sources.first(4) }
  end

  def top_sites(rag, account_id, vector)
    literal = "[#{vector.map { |x| x.is_a?(Numeric) ? x : 0 }.join(',')}]"
    cfg = Ai::HubConfig.load(account_id)
    embedding_column = Ai::RagEmbeddingIndex.column_for(
      account_id, rag_settings: rag, model_providers: cfg[:model_providers]
    )
    sql = "SELECT metadata->>'site' AS site FROM #{ActiveRecord::Base.connection.quote_table_name(rag['table'].presence || 'ai_tools_docs')} " \
          "WHERE account_id = :a ORDER BY #{embedding_column} <=> :vector::vector LIMIT :k"
    binds = { a: account_id, vector: literal, k: (rag['topK'] || 4).to_i }
    ActiveRecord::Base.connection.select_values(ActiveRecord::Base.sanitize_sql_array([sql, binds])).compact
  end

  def verify(query)
    router = Ai::HubRouter.new(account_id: query.account_id, conversation_id: "gap-verify-#{query.id}", inbox_id: nil,
                               question: query.question, custom_attributes: {}, history: [], dry_run: true, skip_intent: true)
    result = router.call
    passed = router.unanswered.blank? && result[:handoff] != true && result[:source].to_s.in?(%w[ai_tools-rag cache])
    { 'passed' => passed, 'source' => result[:source], 'reply' => result[:reply].to_s.first(400) }
  end

  def record_verification(query, verification)
    verification = verification.merge('checked_at' => Time.current.iso8601)
    attrs = { ai_analysis: query.ai_analysis.to_h.merge('verification' => verification) }
    if verification['passed']
      attrs.merge!(status: 'resolved', resolved_at: Time.current, resolved_by_id: query.fix_approved_by_id)
      resolve_duplicates(query)
    end
    query.update!(attrs)
  end

  def resolve_duplicates(query)
    AiToolsAiUnansweredQuery.where(account_id: query.account_id, question_normalized: query.question_normalized, status: 'open')
                        .where.not(id: query.id)
                        .update_all(status: 'resolved', resolved_at: Time.current, resolved_by_id: query.fix_approved_by_id)
  end
end
