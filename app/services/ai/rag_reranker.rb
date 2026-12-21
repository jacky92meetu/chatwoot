# Reranks RAG candidate chunks with the account's rerank model, returning the best top_k rows.
module Ai
  class RagReranker
    DOC_CHARS = 1500

    def initialize(cfg:, account_id:, client: nil)
      @cfg = cfg
      @account_id = account_id
      @client = client
    end

    def rerank(question:, rows:, top_k:)
      rows = Array(rows)
      return { rows: rows.first(top_k), reranked: false } if rows.empty?

      docs = rows.map { |row| row['content'].to_s.squish.first(DOC_CHARS) }
      ranked = rerank_client.rerank(rerank_model, question.to_s, docs, top_n: top_k)
      ordered = Array(ranked).filter_map do |item|
        row = rows[item[:index].to_i]
        row && row.merge('rerank_score' => item[:score])
      end
      return { rows: rows.first(top_k), reranked: false, failed: true, model: rerank_model } if ordered.empty?

      { rows: ordered.first(top_k), reranked: true, model: rerank_model, candidates: rows.length }
    rescue StandardError => e
      Rails.logger.warn("[Ai::RagReranker] account=#{@account_id} rerank failed: #{e.class}: #{e.message}")
      { rows: rows.first(top_k), reranked: false, failed: true, model: rerank_model }
    end

    private

    def rerank_client
      @client || Ai::LlmClients.for(@cfg, 'rerank', account_id: @account_id)
    end

    def rerank_model
      @cfg[:model_providers].to_h.dig('rerank', 'model').presence || Ai::SpokeRouting::DEFAULT_RERANK_MODEL
    end
  end
end
