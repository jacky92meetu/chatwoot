# Indexes approved FAQ fixes and replays the original question through production routing (dry run, nothing is sent).
# Keyword-rule fixes are replayed with intent routing enabled and do not require indexing.
class Ai::GapFixIndexJob < ApplicationJob
  queue_as :low
  sidekiq_options timeout: 600

  def perform(query_id, index_faq: true, intent_rule: false)
    query = AiToolsAiUnansweredQuery.find_by(id: query_id)
    return unless query && query.fix_status == 'approved'
    return if skip_if_account_suspended(query.account_id)
    return if skip_if_ai_disabled(query.account_id)

    alias_generation_error = index_faq_source_with_quota(query) if index_faq
    record_verification(query, verified_result(query, index_faq, intent_rule, alias_generation_error))
  rescue StandardError => e
    Rails.logger.warn("[Ai::GapFixIndexJob] gap=#{query_id} #{e.class}: #{e.message}")
    record_verification(query, { 'passed' => false, 'error' => e.message.to_s.first(300) }) if query
  end

  private

  def ensure_index_quota(query)
    AiTools::RagReindexQuota.ensure_available!(
      query.account_id, message: 'Not enough AI credits to index this fix. Please top up AI credits and try again.'
    )
  end

  def index_faq_source_with_quota(query)
    ensure_index_quota(query)
    index_faq_source(query)
  end

  def index_faq_source(query)
    entry = AiToolsAiGapFaqEntry.find_by(id: query.ai_analysis.to_h['approved_entry_id'])
    raise 'The FAQ entry was not found' unless entry

    alias_generation_error = create_query_aliases(entry, query) if entry.query_aliases.count.zero?
    source = AiToolsRagSource.find_by(account_id: query.account_id, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME)
    raise 'The FAQ source was not found' unless source

    Ai::RagIndexer.index_entry(query.account, source, Ai::GapFaqWriter.entry_key(source, entry), entry.indexed_text)
    alias_generation_error
  end

  def create_query_aliases(entry, query)
    Ai::GapFaqAliasManager.new(entry: entry, query: query).call
  end

  # FAQ fixes are verified with one batched embedding request, without a chat LLM call, unless full replay is enabled.
  def verify_with(query, index_faq, intent_rule: false)
    return verify(query, skip_intent: false) if intent_rule
    return verify(query) unless index_faq
    return verify_with_retrieval(query) if Ai::GapSettings.for(query.account_id)['fullVerify']

    verify_retrieval(query)
  end

  def verify_with_retrieval(query)
    replay = verify(query)
    retrieval = verify_retrieval(query)
    replay.merge(
      'passed' => replay['passed'] && retrieval['passed'],
      'paraphrase_verification' => retrieval['queries']
    )
  end

  def verified_result(query, index_faq, intent_rule, alias_generation_error)
    verification = verify_with(query, index_faq, intent_rule: intent_rule)
    verification['alias_generation_error'] = alias_generation_error if alias_generation_error.present?
    verification
  end

  def verify_retrieval(query, index_faq: true)
    cfg = Ai::HubConfig.load(query.account_id)
    rag = cfg[:ai_tools_rag] || {}
    source = AiToolsRagSource.find_by(account_id: query.account_id, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME)
    raise 'The FAQ source was not found' unless source

    key = verification_source_key(query, source, index_faq)
    query_results = retrieval_results(cfg, rag, query.account_id, verification_questions(query, index_faq), key)
    {
      'passed' => key.present? && query_results.all? { |result| result['passed'] },
      'source' => 'retrieval',
      'mode' => 'retrieval',
      'top_sources' => query_results.flat_map { |result| result['top_sources'] }.uniq.first(4),
      'queries' => query_results
    }
  end

  def verification_source_key(query, source, index_faq)
    entry = AiToolsAiGapFaqEntry.find_by(id: query.ai_analysis.to_h['approved_entry_id']) if index_faq
    return Ai::GapFaqWriter.entry_key(source, entry) if entry

    (source.value.presence || source.default_value).to_h['source_key'].to_s
  end

  def verification_questions(query, index_faq)
    return [query.question] unless index_faq

    entry = AiToolsAiGapFaqEntry.find_by(id: query.ai_analysis.to_h['approved_entry_id'])
    [query.question] + Array(entry&.query_aliases&.order(:id)&.pluck(:question))
  end

  def retrieval_results(cfg, rag, account_id, questions, key)
    return embedding_results(cfg, rag, account_id, questions, key) if vector_search_compatible?(cfg, rag, account_id)

    keyword_results(rag, account_id, questions, key)
  end

  def vector_search_compatible?(cfg, rag, account_id)
    Ai::RagEmbeddingIndex.vector_search_compatible?(account_id, rag_settings: rag, model_providers: cfg[:model_providers])
  end

  def embedding_results(cfg, rag, account_id, questions, key)
    embeddings = embedding_response(cfg, rag, account_id, questions)
    questions.each_with_index.map do |question, index|
      vector = Ai::RagEmbeddingIndex.query_vector(
        account_id, embeddings[index]['embedding'], rag_settings: rag, model_providers: cfg[:model_providers]
      )
      verification_result(question, top_sites(rag, account_id, vector), key)
    end
  end

  def embedding_response(cfg, rag, account_id, questions)
    client = Ai::LlmClients.for(cfg, 'embedding', account_id: account_id)
    dimensions = Ai::RagEmbeddingIndex.request_dimensions(rag)
    response = if dimensions
                 client.embeddings(rag['embeddingModel'], questions, dimensions: dimensions)
               else
                 client.embeddings(rag['embeddingModel'], questions)
               end
    embeddings = Array(response['data']).each_with_index.sort_by { |item, index| item.fetch('index', index).to_i }.map(&:first)
    raise 'The embedding service returned an incomplete verification response' unless embeddings.length == questions.length

    embeddings
  end

  def keyword_results(rag, account_id, questions, key)
    questions.map do |question|
      sites = Ai::KeywordSearch.search(
        account_id: account_id, question: question,
        table: rag['table'].presence || 'ai_tools_docs', limit: (rag['topK'] || 4).to_i
      ).filter_map { |row| row['source'] }
      verification_result(question, sites, key)
    end
  end

  def verification_result(question, sites, key)
    { 'question' => question, 'passed' => key.present? && sites.include?(key),
      'top_sources' => sites.first(4) }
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

  def verify(query, skip_intent: true)
    router = Ai::HubRouter.new(account_id: query.account_id, conversation_id: "gap-verify-#{query.id}", inbox_id: nil,
                               question: query.question, custom_attributes: {}, history: [], dry_run: true, skip_intent: skip_intent)
    result = router.call
    matching_rule_reply = matching_rule_reply?(query, router, result, skip_intent)
    answered_source = result[:source].to_s.in?(%w[ai_tools-rag cache]) || matching_rule_reply
    passed = router.unanswered.blank? && result[:handoff] != true && answered_source
    { 'passed' => passed, 'source' => result[:source], 'reply' => result[:reply].to_s.first(400) }
  end

  def matching_rule_reply?(query, router, result, skip_intent)
    return false if skip_intent

    approved_rule = query.ai_analysis.to_h['approved_rule']
    trace = router.trace.to_h
    approved_rule.present? && trace[:intent_source] == 'keyword' && trace[:intent].to_s == approved_rule &&
      result[:reply].present?
  end

  def record_verification(query, verification)
    verification = verification.merge('checked_at' => Time.current.iso8601)
    attrs = { ai_analysis: query.ai_analysis.to_h.merge('verification' => verification) }
    if verification['passed']
      attrs.merge!(status: 'resolved', resolved_at: Time.current, resolved_by_id: query.fix_approved_by_id)
      resolve_duplicates(query)
    elsif query.status == 'resolved'
      attrs.merge!(status: 'open', resolved_at: nil, resolved_by_id: nil)
    end
    query.update!(attrs)
  end

  def resolve_duplicates(query)
    AiToolsAiUnansweredQuery.where(account_id: query.account_id, question_normalized: query.question_normalized, status: 'open')
                        .where.not(id: query.id)
                        .update_all(status: 'resolved', resolved_at: Time.current, resolved_by_id: query.fix_approved_by_id)
  end
end
