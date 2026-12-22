# Cheap query expansion used only after a RAG miss (NO_ANSWER): adds synonyms, acronym meanings and
# common Malay/English equivalents so the next retrieval finds the right chunks.
module Ai
  class RagQueryExpander
    MAX_TERMS = 10

    def initialize(cfg:, account_id:)
      @cfg = cfg
      @account_id = account_id
    end

    def call(question:)
      model = @cfg[:ai_tools_rag].to_h['chatModel'].to_s
      return nil if model.blank? || question.to_s.strip.blank?

      response = Ai::LlmCallTracker.track('rag_query_expansion') do
        Ai::LlmClients.for(@cfg, 'chat', account_id: @account_id).chat(
          { model: model, temperature: 0, max_tokens: 80, reasoning: { enabled: false },
            messages: [{ role: 'system', content: PROMPT }, { role: 'user', content: question.to_s }] }
        )
      end
      first = response.is_a?(Array) ? response.first : response
      text = first.to_s.strip.lines.first.to_s.strip
      text.presence&.first(400)
    rescue StandardError => e
      Rails.logger.warn("[Ai::RagQueryExpander] account=#{@account_id} failed: #{e.class}: #{e.message}")
      nil
    end

    PROMPT = <<~PROMPT.freeze
      Rewrite the customer question into a concise knowledge-base search query.
      Include useful synonyms, acronym expansions, and English/Malay/Chinese keywords when relevant.
      Reply with the search query only, no explanation.
    PROMPT
  end
end
