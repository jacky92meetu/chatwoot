class Ai::RagContextualizer
  DEFAULT_MODEL = Ai::ModelProviders::DEFAULT_CONTEXTUAL_MODEL
  PROMPT_VERSION = 1

  def initialize(cfg:, account_id:)
    @cfg = cfg
    @account_id = account_id
  end

  def call(title:, page_content:)
    model = @cfg[:model_providers].to_h.dig('contextual', 'model').presence || DEFAULT_MODEL
    response, = Ai::LlmCallTracker.track('rag_contextual_indexing') do
      Ai::LlmClients.for(@cfg, 'contextual', account_id: @account_id).chat(
        { model: model, temperature: 0, max_tokens: 100, reasoning: { enabled: false },
          messages: [
            { role: 'system', content: PROMPT },
            { role: 'user', content: "PAGE TITLE: #{title}\n\nPAGE CONTENT:\n#{page_content.to_s.first(12_000)}" }
          ] }
      )
    end
    context = response.dig('choices', 0, 'message', 'content').to_s.squish
    raise 'Contextual retrieval model returned an empty page context' if context.blank?

    usage = response['usage'].to_h
    {
      context: context,
      model: model,
      tokens: usage['prompt_tokens'].to_i + usage['completion_tokens'].to_i,
      cost: usage['cost'].to_f
    }
  end

  PROMPT = <<~PROMPT.freeze
    Write one short, factual context line that situates a knowledge-base passage within its source page.
    Use only the provided title and page content. Do not answer questions, add facts, or include markdown.
    Return only the context line, in English, no more than 35 words.
  PROMPT
end
