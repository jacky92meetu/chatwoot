# Narrows the API spokes a customer message could mean before an LLM chooses: embedding similarity first, then an
# optional reranker over the best candidates. Returns nil whenever it cannot help so the caller keeps the old routing.
class Ai::SpokeRanker
  Result = Struct.new(:names, :direct, :source, :scores, keyword_init: true)

  # embedder: optional callable(model, input, **options) so the caller can reuse the question's vector.
  def initialize(cfg:, account_id:, settings: nil, embedder: nil)
    @embedder = embedder
    @cfg = cfg
    @account_id = account_id
    @settings = settings || Ai::SpokeRouting.for(account_id)
  end

  def rank(question, spoke_configs)
    return nil unless @settings['enabled'] && question.to_s.strip.present? && spoke_configs.present?
    return Result.new(names: spoke_configs.keys, source: 'all', scores: {}) if spoke_configs.size <= @settings['topK']

    scored = embedding_scores(question, spoke_configs)
    return nil unless scored

    top = scored.first(@settings['candidates'])
    @settings['rerank'] ? rerank(question, top, spoke_configs) : embedding_result(scored)
  end

  private

  def embedding_result(scored)
    Result.new(names: scored.first(@settings['topK']).map(&:first), source: 'embedding', scores: scored.to_h)
  end

  # [[name, similarity]] best first, or nil when some spoke has no current vector (an embed run is queued).
  def embedding_scores(question, spoke_configs)
    model = @cfg[:ai_tools_rag].to_h['embeddingModel'].to_s
    return nil if model.blank?

    vector = query_vector(model, question)
    rows = fetch_scores(vector, spoke_configs.keys)
    current = rows.select { |row| current_digest?(row, model, spoke_configs[row['name']]) }
    if current.size < spoke_configs.size
      Ai::SpokeEmbedJob.enqueue(@account_id)
      return nil
    end

    current.sort_by { |r| -r['score'].to_f }.map { |r| [r['name'], r['score'].to_f] }
  end

  def query_vector(model, question)
    dimensions = embedding_dimensions
    options = dimensions ? { dimensions: dimensions } : {}
    embedder = @embedder || Ai::LlmClients.for(@cfg, 'embedding', account_id: @account_id).method(:embeddings)
    response = embedder.call(model, question.to_s, **options)
    Ai::EmbeddingNormalizer.normalize(response.dig('data', 0, 'embedding'))
  end

  def current_digest?(row, model, spoke)
    dimensions = embedding_dimensions
    row['digest'] == Ai::SpokeEmbedder.digest_for(model, spoke, dimensions: dimensions)
  end

  def embedding_dimensions
    Ai::RagEmbeddingIndex.request_dimensions(@cfg[:ai_tools_rag])
  end

  def fetch_scores(vector, names)
    sql = AiToolsSpokeConfig.sanitize_sql_array([<<~SQL.squish, "[#{vector.join(',')}]", @account_id, names])
      SELECT name, intent_embedding_digest AS digest, 1 - (intent_embedding <=> ?::vector) AS score
      FROM ai_tools_spoke_configs
      WHERE account_id = ? AND name IN (?) AND intent_embedding IS NOT NULL
    SQL
    AiToolsSpokeConfig.connection.select_all(sql).to_a
  end

  def rerank(question, top, spoke_configs)
    docs = top.map { |name, _| Ai::SpokeEmbedder.text_for(spoke_configs[name]) }
    ranked = rerank_client.rerank(rerank_model, question.to_s, docs, top_n: @settings['topK'])
    names = ranked.filter_map { |r| top[r[:index]]&.first }
    return embedding_result(top) if names.empty?

    scores = ranked.to_h { |r| [top[r[:index]]&.first, r[:score]] }
    Result.new(names: names, direct: direct_choice(ranked, names), source: 'rerank', scores: scores)
  rescue StandardError => e
    Rails.logger.warn("[Ai::SpokeRank] rerank failed, using embedding order: #{e.message}")
    embedding_result(top)
  end

  def direct_choice(ranked, names)
    best = ranked.first[:score]
    runner_up = ranked[1] ? ranked[1][:score] : 0.0
    clear = best >= @settings['directScore'] / 100.0 && (best - runner_up) >= @settings['directMargin'] / 100.0
    clear ? names.first : nil
  end

  def rerank_client
    Ai::LlmClients.for(@cfg, 'rerank', account_id: @account_id)
  end

  def rerank_model
    @cfg[:model_providers].to_h['rerank'].to_h['model'].presence || Ai::SpokeRouting::DEFAULT_RERANK_MODEL
  end
end
