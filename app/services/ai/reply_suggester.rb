# Drafts a reply for the agent from the account's RAG knowledge and the earlier messages of the conversation.
# Nothing is sent or saved: the agent reviews the draft in the reply box. Each draft is one chat call, logged as source `reply_suggestion`,
# limited per day by Ai::ReplySuggestionFeature and charged with the `reply_suggestion` action credits.
class Ai::ReplySuggester
  class Error < StandardError; end

  HISTORY_LIMIT = 20
  MESSAGE_CHARS = 700
  EVIDENCE_CHARS = 1200
  VECTOR_LIMIT = 6
  KEYWORD_LIMIT = 3
  MAX_TOKENS = 700

  SYSTEM_PROMPT = <<~PROMPT.freeze
    You draft a reply that a human support agent will review and send to a customer.
    Use ONLY the KNOWLEDGE excerpts and the conversation. Never invent prices, policies, links, order data or promises.
    Answer the customer's latest message in the customer's language, in a friendly, concise tone, in plain text without markdown headings.
    Do not repeat what an agent already told the customer. If the knowledge does not contain the answer, write a short reply that asks
    for the missing detail or says a colleague will follow up, and do not guess.
    Return only the reply text, with no preface, no quotes and no notes.
  PROMPT

  def initialize(conversation:, user: nil, instruction: nil)
    @conversation = conversation
    @account_id = conversation.account_id
    @user = user
    @instruction = instruction.to_s.squish.presence
  end

  def call
    Ai::ReplySuggestionFeature.check!(@account_id)
    question = latest_customer_message
    raise Error, 'There is no customer message to reply to yet.' if question.blank?

    Ai::ActionCharges.ensure_credits!(@account_id, Ai::ReplySuggestionFeature::ACTION)
    cfg = Ai::HubConfig.load(@account_id)
    model = suggest_model(cfg)
    raise Error, 'No chat model configured for the AI hub.' if model.blank?

    result, = Ai::LlmCallTracker.track(Ai::ReplySuggestionFeature::SOURCE) do
      evidence = retrieve(cfg, question)
      [evidence, draft(cfg, model, question, evidence)]
    end
    evidence, text = result
    raise Error, 'The AI returned an empty suggestion. Try again.' if text.blank?

    charged = Ai::ActionCharges.charge!(@account_id, Ai::ReplySuggestionFeature::ACTION,
                                        reference: { type: 'Conversation', id: @conversation.id }, reason: 'reply_suggestion')
    { suggestion: text, model: model, grounded: evidence.any?, sources: evidence.filter_map { |row| row['source'] }.uniq.first(5),
      credits_charged: charged, daily: Ai::ReplySuggestionFeature.status(@account_id) }
  end

  private

  def messages
    @messages ||= @conversation.messages.where(private: false, message_type: %i[incoming outgoing]).where.not(content: [nil, ''])
                               .reorder(created_at: :desc).limit(HISTORY_LIMIT).to_a.reverse
  end

  def latest_customer_message
    incoming = messages.reverse.find(&:incoming?)
    return incoming.content.to_s.squish if incoming

    # Personal WhatsApp group messages from the owner's number arrive as outgoing messages.
    fallback = messages.reverse.find { |message| !ai_message?(message) }
    fallback&.content.to_s.squish
  end

  def ai_message?(message)
    message.content_attributes.to_h['ai_generated'].present? ||
      %w[AgentBot Captain::Assistant].include?(message.sender_type.to_s)
  end

  def suggest_model(cfg)
    cfg[:model_providers].to_h['suggest'].to_h['model'].presence || (cfg[:ai_tools_rag] || {})['chatModel']
  end

  def retrieve(cfg, question)
    rag = cfg[:ai_tools_rag] || {}
    sites = Array(cfg[:sites]).map { |site| site['source_key'].presence || site['url'].to_s }.reject(&:blank?)
    table = rag['table'].presence || 'ai_tools_docs'
    vector_rows = vector_matches(cfg, rag, table, sites, search_text(question))
    keyword_rows = Ai::KeywordSearch.search(account_id: @account_id, question: question, table: table, sites: sites, limit: KEYWORD_LIMIT)
    (vector_rows + keyword_rows).uniq { |row| row['content'] }.first(VECTOR_LIMIT + KEYWORD_LIMIT)
  end

  # The last two customer messages, so a short follow-up such as "and the price?" still finds the topic.
  def search_text(question)
    earlier = messages.select(&:incoming?).map { |m| m.content.to_s.squish }.reverse.second
    [earlier, question].compact.join(' ').first(1000)
  end

  def vector_matches(cfg, rag, table, sites, text)
    return [] unless Ai::RagEmbeddingIndex.vector_search_compatible?(
      @account_id, rag_settings: rag, model_providers: cfg[:model_providers]
    )

    vector = embed(cfg, rag, text)
    return [] if vector.blank?

    connection = ActiveRecord::Base.connection
    site_sql = sites.any? ? " AND metadata->>'site' = ANY(string_to_array(:sites, ','))" : ''
    embedding_column = Ai::RagEmbeddingIndex.column_for(
      @account_id, rag_settings: rag, model_providers: cfg[:model_providers]
    )
    sql = "SELECT \"pageContent\" AS content, metadata->>'source' AS source FROM #{connection.quote_table_name(table)} " \
          "WHERE account_id = :a#{site_sql} ORDER BY #{embedding_column} <=> :vector::vector LIMIT :k"
    binds = { a: @account_id, vector: "[#{vector.map { |x| x.is_a?(Numeric) ? x : 0 }.join(',')}]", k: VECTOR_LIMIT }
    binds[:sites] = sites.join(',') if sites.any?
    connection.select_all(ActiveRecord::Base.sanitize_sql_array([sql, binds])).to_a
  end

  def embed(cfg, rag, text)
    return if rag['embeddingModel'].blank?

    dimensions = Ai::RagEmbeddingIndex.request_dimensions(rag)
    client = Ai::LlmClients.for(cfg, 'embedding', account_id: @account_id)
    data = if dimensions
             client.embeddings(rag['embeddingModel'], text, dimensions: dimensions)
           else
             client.embeddings(rag['embeddingModel'], text)
           end
    vector = Ai::RagEmbeddingIndex.query_vector(
      @account_id, data.dig('data', 0, 'embedding'), rag_settings: rag, model_providers: cfg[:model_providers]
    )
    vector if vector.is_a?(Array)
  end

  def draft(cfg, model, question, evidence)
    data = Ai::LlmClients.for(cfg, 'suggest', account_id: @account_id).chat(
      { model: model, temperature: 0.3, max_tokens: MAX_TOKENS, reasoning: { enabled: false },
        messages: [{ role: 'system', content: SYSTEM_PROMPT }, { role: 'user', content: user_prompt(question, evidence) }] }
    )
    data.dig('choices', 0, 'message', 'content').to_s.strip
  end

  def user_prompt(question, evidence)
    knowledge = evidence.each_with_index.map { |row, i| "[#{i + 1}] #{row['content'].to_s.squish.truncate(EVIDENCE_CHARS)}" }
    <<~TEXT
      KNOWLEDGE:
      #{knowledge.presence&.join("\n\n") || '(no matching knowledge found)'}

      CONVERSATION (oldest first):
      #{transcript}
      #{agent_instruction}
      LATEST CUSTOMER MESSAGE: #{question}
    TEXT
  end

  def agent_instruction
    return '' if @instruction.blank?

    "\nAGENT INSTRUCTIONS: #{@instruction.truncate(1000)}\n"
  end

  def transcript
    messages.map do |message|
      speaker = message.incoming? ? 'Customer' : 'Agent'
      "#{speaker}: #{message.content.to_s.squish.truncate(MESSAGE_CHARS)}"
    end.join("\n")
  end
end
