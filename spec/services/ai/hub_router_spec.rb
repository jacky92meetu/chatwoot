require 'rails_helper'

RSpec.describe Ai::HubRouter do
  let(:chatwoot) do
    instance_double(Ai::ChatwootClient, send_message: true, toggle_status: true, set_custom_attributes: true)
  end

  let(:router) do
    described_class.new(account_id: 1, conversation_id: 1, inbox_id: 1, question: 'hi').tap do |instance|
      instance.instance_variable_set(:@cfg, { ai_show_name: 'Melorita', settings: {}, messages: {}, ai_tools_rag: {}, instructions: {} })
      instance.instance_variable_set(:@chatwoot, chatwoot)
      instance.instance_variable_set(:@intent, 'greeting')
      instance.instance_variable_set(:@route, 'direct')
      allow(instance).to receive(:cache_rag_result)
      allow(instance).to receive(:save_history)
    end
  end

  let(:result) do
    {
      reply: 'Hello there', reply_core: 'Hello there', source: 'direct', handoff: false,
      set_pending_flag: false, clear_pending_flag: false
    }
  end

  before do
    allow(AiTools::AiQuota).to receive(:consume!).and_return({ ok: true, mode: 'cycle', remaining: 10 })
    allow(AiTools::AiQuota).to receive(:exhausted_message).and_return('No AI credits left.')
  end

  describe 'source tags' do
    it 'removes internal [Source: ...] tags from the reply' do
      text = 'Use pak choy [Source: abc#page=3]. Rotate often [Source: a#page=1; b#page=2].'

      expect(router.send(:strip_source_tags, text)).to eq('Use pak choy. Rotate often.')
    end
  end

  describe 'greeting keywords' do
    let(:greeting) { { 'name' => 'greeting', 'keywords' => %w[hi hello], 'direct' => true, 'directMessage' => 'greeting' } }

    before { allow(router).to receive(:intents).and_return([greeting]) }

    it 'matches a plain greeting' do
      expect(router.send(:best_keyword_intent, 'hi')).to eq(greeting)
      expect(router.send(:best_keyword_intent, 'hi how are you')).to eq(greeting)
    end

    it 'does not treat a greeting plus a real question as a greeting' do
      expect(router.send(:best_keyword_intent, 'hi. saya nak tahu apa itu mwd')).to be_nil
    end
  end

  describe 'spoke answers and the cache' do
    before { router.instance_variable_set(:@trace, {}) }

    it 'is not spoke related for a plain RAG question' do
      allow(router).to receive(:intents).and_return([{ 'name' => 'general' }])
      router.instance_variable_set(:@intent, 'general')

      expect(router.send(:spoke_related?)).to be(false)
    end

    it 'is spoke related when an API spoke is pending, used or mapped to the intent' do
      allow(router).to receive(:intents).and_return([{ 'name' => 'order', 'spoke' => 'orders' }])
      router.instance_variable_set(:@intent, 'order')
      expect(router.send(:spoke_related?)).to be(true)

      router.instance_variable_set(:@intent, 'other')
      router.instance_variable_set(:@trace, { spoke: 'orders' })
      expect(router.send(:spoke_related?)).to be(true)

      router.instance_variable_set(:@trace, {})
      router.instance_variable_set(:@pending_spoke, 'orders')
      expect(router.send(:spoke_related?)).to be(true)
    end

    it 'never writes a spoke related answer to the cache' do
      allow(router).to receive(:cache_rag_result).and_call_original
      allow(router).to receive(:spoke_related?).and_return(true)
      router.instance_variable_set(:@route, 'rag')
      router.instance_variable_set(:@cache_key, { hash: 'h' })
      allow(router).to receive(:upsert_cache)

      router.send(:cache_rag_result, { reply: 'x', source: 'ai_tools-rag' })

      expect(router).not_to have_received(:upsert_cache)
    end

    it 'caches a RAG answer with retrieved context even without a lexical match' do
      allow(router).to receive(:cache_rag_result).and_call_original
      allow(router).to receive(:intents).and_return([{ 'name' => 'general' }])
      router.instance_variable_set(:@intent, 'general')
      router.instance_variable_set(:@route, 'rag')
      router.instance_variable_set(:@cache_key, { hash: 'h' })
      router.instance_variable_set(:@trace, { rag_context_count: 4, rag_lexical_count: 0 })
      allow(router).to receive(:upsert_cache)

      router.send(:cache_rag_result, { reply: 'x', source: 'ai_tools-rag' })

      expect(router).to have_received(:upsert_cache)
    end

    it 'does not cache a RAG answer with no retrieved context' do
      allow(router).to receive(:cache_rag_result).and_call_original
      allow(router).to receive(:intents).and_return([{ 'name' => 'general' }])
      router.instance_variable_set(:@intent, 'general')
      router.instance_variable_set(:@route, 'rag')
      router.instance_variable_set(:@cache_key, { hash: 'h' })
      router.instance_variable_set(:@trace, { rag_context_count: 0, rag_lexical_count: 2 })
      allow(router).to receive(:upsert_cache)

      router.send(:cache_rag_result, { reply: 'x', source: 'ai_tools-rag' })

      expect(router).not_to have_received(:upsert_cache)
    end
  end

  describe '#scrub_pii' do
    let(:guard) { instance_double(Ai::PiiGuard, redact: { 'safe_text' => 'My email is [EMAIL]' }) }

    before { allow(Ai::PiiGuard).to receive(:new).and_return(guard) }

    it 'returns the raw text without calling PII Guard by default' do
      expect(router.send(:scrub_pii, 'My email is a@b.com')).to eq('My email is a@b.com')
      expect(guard).not_to have_received(:redact)
    end

    it 'does not redact when only one of the feature gate and account switch is enabled' do
      router.instance_variable_set(:@cfg, router.instance_variable_get(:@cfg).merge(settings: { 'piiGuardFeatureEnabled' => true }))
      expect(router.send(:scrub_pii, 'My email is a@b.com')).to eq('My email is a@b.com')

      router.instance_variable_set(:@cfg, router.instance_variable_get(:@cfg).merge(settings: { 'piiGuardEnabled' => true }))
      expect(router.send(:scrub_pii, 'My email is a@b.com')).to eq('My email is a@b.com')
      expect(guard).not_to have_received(:redact)
    end

    it 'redacts through PII Guard when both the feature gate and account switch are enabled' do
      router.instance_variable_set(:@cfg, router.instance_variable_get(:@cfg).merge(
        settings: { 'piiGuardFeatureEnabled' => true, 'piiGuardEnabled' => true }
      ))

      expect(router.send(:scrub_pii, 'My email is a@b.com')).to eq('My email is [EMAIL]')
    end
  end

  describe '#finish' do
    it 'sends the reply prefixed with the configured showName' do
      router.send(:finish, result)

      expect(chatwoot).to have_received(:send_message).with(1, 1, "Melorita\nHello there", private: false, in_reply_to: nil,
                                                                                         source_message_id: nil)
    end

    it 'stores the unprefixed reply in the chat history' do
      router.send(:finish, result)

      expect(router).to have_received(:save_history).with('Hello there')
    end

    it 'caches the unprefixed reply' do
      router.send(:finish, result)

      expect(router).to have_received(:cache_rag_result).with(hash_including(reply: 'Hello there'))
    end

    it 'returns the prefixed reply without sending it on a dry run' do
      router.instance_variable_set(:@dry_run, true)

      output = router.send(:finish, result)

      expect(output[:reply]).to eq("Melorita\nHello there")
      expect(chatwoot).not_to have_received(:send_message)
    end

    it 'consumes one credit for the source message' do
      router.instance_variable_set(:@source_message_id, 99)

      router.send(:finish, result)

      expect(AiTools::AiQuota).to have_received(:consume!).with(1, reference: { type: 'message', id: 99 }, reason: 'usage')
    end

    it 'does not consume credit for a handoff-only reply' do
      router.send(:finish, result.merge(handoff: true))

      expect(AiTools::AiQuota).not_to have_received(:consume!)
      expect(chatwoot).to have_received(:toggle_status).with(1, 1, 'open')
      expect(router).not_to have_received(:save_history)
    end

    it 'sends the exhausted message instead of the AI answer when the quota cannot be consumed' do
      allow(AiTools::AiQuota).to receive(:consume!).and_return({ ok: false, mode: 'credit', remaining: 0 })

      output = router.send(:finish, result)

      expect(chatwoot).to have_received(:send_message).with(1, 1, "Melorita\nNo AI credits left.", private: false, in_reply_to: nil)
      expect(chatwoot).to have_received(:toggle_status).with(1, 1, 'open')
      expect(router).not_to have_received(:save_history)
      expect(output[:source]).to eq('quota-exceeded')
    end

    it 'quotes the source message when the inbox setting is enabled' do
      allow(Inbox).to receive(:find_by).and_return(instance_double(Inbox, ai_reply_quote?: true))
      router.instance_variable_set(:@source_message_id, 99)

      router.send(:finish, result)

      expect(chatwoot).to have_received(:send_message).with(1, 1, "Melorita\nHello there", private: false, in_reply_to: 99,
                                                                                         source_message_id: 99)
    end

    it 'records an unanswered fallback reply' do
      allow(Ai::UnansweredQueryLogger).to receive(:log!)
      router.instance_variable_set(:@question, 'hi')
      router.instance_variable_set(:@unanswered, {
                                     reason: 'model_no_answer', attempts: 1,
                                     context_count: 0, rag_sources: [], handoff_requested: true
                                   })

      router.send(:finish, result.merge(source: 'ai_tools-rag'))

      expect(Ai::UnansweredQueryLogger).to have_received(:log!)
        .with(hash_including(reason: 'model_no_answer', outcome: 'fallback_reply', question: 'hi'))
    end

    it 'does not record a knowledge gap during a dry run' do
      allow(Ai::UnansweredQueryLogger).to receive(:log!)
      router.instance_variable_set(:@dry_run, true)
      router.instance_variable_set(:@unanswered, { reason: 'no_context', attempts: 1 })

      router.send(:finish, result)

      expect(Ai::UnansweredQueryLogger).not_to have_received(:log!)
    end

    it 'records a playground knowledge gap without a conversation, quota or reply' do
      allow(Ai::UnansweredQueryLogger).to receive(:log!)
      router.instance_variable_set(:@dry_run, true)
      router.instance_variable_set(:@gap_origin, 'playground')
      router.instance_variable_set(:@question, 'hi')
      router.instance_variable_set(:@unanswered, { reason: 'no_context', attempts: 1 })

      router.send(:finish, result)

      expect(Ai::UnansweredQueryLogger).to have_received(:log!)
        .with(hash_including(origin: 'playground', conversation_id: nil, reason: 'no_context', outcome: 'playground'))
      expect(AiTools::AiQuota).not_to have_received(:consume!)
      expect(chatwoot).not_to have_received(:send_message)
    end

    it 'records a knowledge gap blocked by quota' do
      allow(Ai::UnansweredQueryLogger).to receive(:log!)
      allow(AiTools::AiQuota).to receive(:consume!).and_return({ ok: false, mode: 'credit', remaining: 0 })
      router.instance_variable_set(:@unanswered, { reason: 'no_docs', attempts: 1 })

      router.send(:finish, result)

      expect(Ai::UnansweredQueryLogger).to have_received(:log!)
        .with(hash_including(reason: 'no_docs', outcome: 'quota_blocked'))
    end
  end

  describe '#evaluate_rag' do
    it 'runs the RAG answer path with the sanitized question and returns its retrieved rows' do
      cfg = { settings: {}, ai_tools_rag: {}, model_providers: {}, sites: [] }
      allow(Ai::HubConfig).to receive(:load).with(1).and_return(cfg)
      instance = described_class.new(account_id: 1, conversation_id: 1, inbox_id: 1, question: 'original')
      allow(instance).to receive(:scrub_pii).with('refund question').and_return('sanitized refund question')
      allow(instance).to receive(:rag_docs_exist?).and_return(true)
      allow(instance).to receive(:embed_question).with('sanitized refund question').and_return('embedding response')
      allow(instance).to receive(:embedding_vector).with('embedding response').and_return([0.1])
      allow(instance).to receive(:rag_answer_with_retry) do |vector|
        instance.instance_variable_set(:@last_rag_rows, [{ 'source' => '/refunds' }])
        expect(vector).to eq([0.1])
        { reply: 'Refunds are available.' }
      end

      result = instance.evaluate_rag('refund question')

      expect(result).to include(answer: 'Refunds are available.', rows: [{ 'source' => '/refunds' }])
    end

    it 'does not embed or answer when the account has no indexed RAG documents' do
      allow(Ai::HubConfig).to receive(:load).with(1).and_return(settings: {}, ai_tools_rag: {}, sites: [])
      instance = described_class.new(account_id: 1, conversation_id: 1, inbox_id: 1, question: 'original')
      allow(instance).to receive(:scrub_pii).and_return('question')
      allow(instance).to receive(:rag_docs_exist?).and_return(false)

      expect(instance).not_to receive(:embed_question)
      expect(instance.evaluate_rag('question')).to include(answer: '', rows: [])
    end
  end

  describe 'embedding reuse' do
    let(:client) { instance_double(Ai::OpenRouter) }

    before do
      router.instance_variable_set(:@cfg, { ai_tools_rag: { 'embeddingModel' => 'emb-model' }, model_providers: {} })
      allow(router).to receive(:llm).with('embedding').and_return(client)
      allow(client).to receive(:embeddings).and_return('data' => [])
    end

    it 'calls the model once for the same text and model' do
      2.times { router.send(:embed_question, 'how about corn') }

      expect(client).to have_received(:embeddings).once
    end

    it 'embeds again when the model, dimensions or text differ' do
      router.send(:embed, 'emb-model', 'how about corn')
      router.send(:embed, 'other-model', 'how about corn')
      router.send(:embed, 'emb-model', 'how about corn', dimensions: 1024)
      router.send(:embed, 'emb-model', 'long bean')

      expect(client).to have_received(:embeddings).exactly(4).times
    end
  end

  describe '#ask_rag_llm' do
    it 'includes source labels and citation rules when cited-answer mode is enabled' do
      cfg = {
        settings: {}, ai_tools_rag: { 'answerStrictness' => 'cited', 'chatModel' => 'answer/model' },
        instructions: {}, sites: []
      }
      router.instance_variable_set(:@cfg, cfg)
      router.instance_variable_set(:@question, 'What is the refund policy?')
      allow(router).to receive(:retrieve_context).and_return(
        [{ 'source' => 'https://example.com/refunds', 'content' => 'Refunds are available within 30 days.' }]
      )
      client = instance_double(Ai::OpenRouter, chat: { 'choices' => [{ 'message' => { 'content' => 'Within 30 days.' } }] })
      allow(router).to receive(:llm).with('chat').and_return(client)

      router.send(:ask_rag_llm, [0.1])

      expect(client).to have_received(:chat) do |prompt|
        system_prompt = prompt[:messages].first[:content]
        expect(system_prompt).to include('Cite the URL or source name next to every factual claim')
        expect(system_prompt).to include('[Source: https://example.com/refunds]')
      end
    end
  end

  describe '#normalize_rag_reply' do
    it 'tracks a model NO_ANSWER as a knowledge gap' do
      router.send(:normalize_rag_reply, 'NO_ANSWER', 0)

      expect(router.instance_variable_get(:@unanswered))
        .to include(reason: 'no_context', attempts: 1, handoff_requested: true)
    end

    it 'tracks an empty answer as a knowledge gap' do
      router.send(:normalize_rag_reply, '   ', 2)

      expect(router.instance_variable_get(:@unanswered))
        .to include(reason: 'empty_response', attempts: 3)
    end
  end

  describe '#build_rag_prompt' do
    it 'disables reasoning output for the RAG answer model' do
      prompt = router.send(:build_rag_prompt, 'context')

      expect(prompt[:reasoning]).to eq(enabled: false)
    end

    it 'adds the matched keyword rule description as a topic hint' do
      router.instance_variable_set(:@intent_source, 'keyword')
      router.instance_variable_set(:@keyword_intent, 'pay')
      allow(router).to receive(:intents).and_return([{ 'name' => 'pay', 'description' => 'Salary questions' }])

      content = router.send(:build_rag_prompt, 'context')[:messages].first[:content]

      expect(content).to include('TOPIC OF THE QUESTION (pay): Salary questions')
    end

    it 'adds no topic hint without a keyword match' do
      expect(router.send(:build_rag_prompt, 'context')[:messages].first[:content]).not_to include('TOPIC OF THE QUESTION')
    end

    it 'always adds the acronym grounding rule' do
      content = router.send(:build_rag_prompt, 'context')[:messages].first[:content]

      expect(content).to include('Do not expand, define, or guess the meaning of an acronym')
    end
  end

  describe '#ask_intent_llm debug logging' do
    let(:llm_client) do
      instance_double(Ai::OpenRouter, chat: { 'choices' => [{ 'message' => { 'content' => '{"intent":"general","spoke":"none"}' } }] })
    end
    let(:intent_router) do
      described_class.new(account_id: 1, conversation_id: 2, inbox_id: 3, question: 'hello').tap do |instance|
        instance.instance_variable_set(:@cfg, {
                                         settings: { 'is_debug' => true },
                                         instructions: { 'global_system_prompt' => 'Always answer politely.' },
                                         spoke_configs: {}
                                       })
        instance.instance_variable_set(:@intent_llm_body, { models: ['vendor/model'] })
        instance.instance_variable_set(:@intent_list, "- general: General questions\n")
        allow(instance).to receive(:spoke_limits).and_return(Ai::SpokeLimits::DEFAULTS)
        allow(instance).to receive(:llm).with('intent').and_return(llm_client)
      end
    end

    before do
      allow(Rails.logger).to receive(:info)
    end

    it 'logs the global instruction and final intent system prompt when debug is enabled' do
      intent_router.send(:ask_intent_llm)

      expect(Rails.logger).to have_received(:info).with(
        a_string_including(
          '[Ai::HubRouter][debug]',
          'intent_global_system_prompt="Always answer politely."',
          'intent_system_prompt="Always answer politely.\\n\\nClassify the customer message'
        )
      )
    end

    it 'does not log the intent prompts when debug is disabled' do
      intent_router.instance_variable_set(:@cfg, intent_router.instance_variable_get(:@cfg).merge(settings: {}))

      intent_router.send(:ask_intent_llm)

      expect(Rails.logger).not_to have_received(:info)
    end
  end

  describe '#retrieve_context' do
    let(:account) { create(:account) }
    let(:site) { 'file://guide#page=1' }

    def insert_rag_doc(account_id, content, first: 0.1)
      values = Array.new(4096, 0.1)
      values[0] = first
      vector = "[#{values.join(',')}]"
      metadata = { 'source' => site, 'site' => site }.to_json
      AiToolsRagRun.connection.execute(
        ActiveRecord::Base.sanitize_sql_array(
          [
            'INSERT INTO ai_tools_docs (account_id, "pageContent", metadata, embedding) VALUES (?, ?, ?::jsonb, ?::vector)',
            account_id, content, metadata, vector
          ]
        )
      )
    end

    it 'merges lexical keyword rows even when the legacy gap hybridSearch setting is disabled' do
      router.instance_variable_set(:@account_id, account.id)
      router.instance_variable_set(:@question, 'What is MWD')
      router.instance_variable_set(:@trace, {})
      router.instance_variable_set(:@cfg, {
                                     ai_tools_rag: { 'table' => 'ai_tools_docs', 'topK' => 4 },
                                     settings: { 'knowledge_gap_ai' => { 'hybridSearch' => false } },
                                     sites: [{ 'source_key' => site }],
                                     instructions: {}
                                   })
      4.times { |i| insert_rag_doc(account.id, "Generic feeding guide mention MWD #{i}.") }
      insert_rag_doc(account.id, '30% Protein Staple: MWD (Modified Wombaroo Diet) or HPS.', first: 0.2)

      rows = router.send(:retrieve_context, Array.new(4096, 0.1))

      expect(rows.map { |row| row['content'] }).to include(a_string_including('Modified Wombaroo Diet'))
      expect(router.instance_variable_get(:@trace)).to include(rag_lexical_count: a_value > 0)
    end

    it 'keeps RRF results within the configured final top K when reranking is off' do
      router.instance_variable_set(:@account_id, account.id)
      router.instance_variable_set(:@question, 'refund policy')
      router.instance_variable_set(:@trace, {})
      router.instance_variable_set(:@cfg, {
                                     ai_tools_rag: { 'table' => 'ai_tools_docs', 'topK' => 2, 'fusionMode' => 'rrf' },
                                     settings: {}, sites: [{ 'source_key' => site }], instructions: {}
                                   })
      3.times { |index| insert_rag_doc(account.id, "Refund policy section #{index}.") }
      allow(Ai::KeywordSearch).to receive(:search).and_return([{ 'content' => 'keyword-only', 'source' => site }])
      allow(Ai::RagFullTextSearch).to receive(:search).and_return([{ 'content' => 'full-text-only', 'source' => site }])

      rows = router.send(:retrieve_context, Array.new(4096, 0.1))

      expect(rows.size).to eq(2)
    end
  end

  describe '#rag_search_query' do
    it 'keeps the message and adds the keyword rule name and description' do
      router.instance_variable_set(:@question, 'what is the salary?')
      router.instance_variable_set(:@intent_source, 'keyword')
      router.instance_variable_set(:@keyword_intent, 'salary_enquiry')
      allow(router).to receive(:intents).and_return([{ 'name' => 'salary_enquiry', 'description' => 'Salary and pay questions' }])

      expect(router.send(:rag_search_query)).to eq('what is the salary? salary enquiry: Salary and pay questions')
    end

    it 'adds the rule keywords missing from the message as search aliases' do
      router.instance_variable_set(:@question, 'what is the salary?')
      router.instance_variable_set(:@intent_source, 'keyword')
      router.instance_variable_set(:@keyword_intent, 'salary_enquiry')
      allow(router).to receive(:intents).and_return([{ 'name' => 'salary_enquiry', 'description' => 'Pay questions',
                                                       'keywords' => %w[salary gaji] }])

      expect(router.send(:rag_search_query)).to eq('what is the salary? salary enquiry: Pay questions (also called: gaji)')
    end

    it 'keeps the customer question without a keyword match' do
      router.instance_variable_set(:@question, 'hi')

      expect(router.send(:rag_search_query)).to eq('hi')
    end
  end

  describe 'AI-only mode (handoffEnabled off)' do
    let(:ai_only_router) do
      described_class.new(account_id: 1, conversation_id: 1, inbox_id: 1, question: 'I want a human').tap do |instance|
        instance.instance_variable_set(:@cfg, {
                                         settings: { 'handoffEnabled' => false, 'aiBotEnabled' => false },
                                         messages: {}, ai_tools_rag: {}, instructions: {}, spokes: {},
                                         intents: [{ 'name' => 'human_request', 'directMessage' => 'handoff', 'direct' => true }]
                                       })
        instance.instance_variable_set(:@custom_attributes, { 'pending_handoff' => true })
        instance.instance_variable_set(:@intent_source, 'keyword')
        allow(instance).to receive(:resolve_intent).and_return('human_request')
      end
    end

    it 'never forces a handoff, even when the AI bot is switched off or a handoff is pending' do
      expect(ai_only_router.send(:resolve_route)).to eq('rag')
      expect(ai_only_router.instance_variable_get(:@clear_pending_handoff)).to be(true)
    end

    it 'tells customers who ask for a person that only the AI assistant is available' do
      ai_only_router.send(:resolve_route)
      reply = { reply: 'Here is the answer.' }
      ai_only_router.send(:add_ai_only_notice, reply)

      expect(reply[:reply]).to start_with("I'm the AI assistant").and end_with('Here is the answer.')
    end

    it 'does not hand off when the AI has no answer' do
      ai_only_router.send(:resolve_route)
      result = ai_only_router.send(:apply_handoff_gate, ai_only_router.send(:result_base), true)

      expect(result).to include(handoff: false, set_pending_flag: false)
    end
  end

  describe 'customer phone context for API spokes' do
    let(:spoke_config) do
      {
        'order' => {
          'description' => 'Look up an order',
          'parameters' => {},
          'api_template' => "curl -X GET 'https://api.test/orders?phone={phone_number}'",
          'ai_data_request_instruction' => ''
        }
      }
    end

    def router_with_phone(phone)
      described_class.new(account_id: 1, conversation_id: 1, inbox_id: 1, question: 'check my order',
                          customer_phone: phone).tap do |instance|
        instance.instance_variable_set(:@cfg, {
                                         settings: {}, messages: {}, instructions: {}, global_vars: {},
                                         spoke_configs: spoke_config
                                       })
        instance.instance_variable_set(:@history, [])
        instance.instance_variable_set(:@intent_llm_body, { models: [] })
        allow(instance).to receive(:spoke_limits).and_return(Ai::SpokeLimits::DEFAULTS)
      end
    end

    it 'fills all reserved phone aliases and does not ask for a phone' do
      router = router_with_phone('+60123456789')

      expect(router.send(:customer_context)).to eq(
        'customer_phone' => '+60123456789',
        'phone_number' => '+60123456789',
        'whatsapp_phone' => '+60123456789'
      )

      result = router.send(:spoke_step2, {
                             pending: '', spoke: 'order', need_match: false, slash: false, args: nil
                           })

      expect(result[:needed]).to be_empty
      expect(result[:action]).to eq('call')
    end

    it 'injects the customer phone into the built spoke request' do
      router = router_with_phone('+60123456789')
      request = { method: 'GET', url: 'https://api.test/orders', headers: {}, body: nil }
      result = AiTools::SpokeRequest::Result.new(status: 200, data: {}, raw: '{}', bytes: 2, ms: 1)
      allow(AiTools::SpokeRequest).to receive(:build).and_return(request)
      allow(AiTools::SpokeRequest).to receive(:perform).and_return(result)
      allow(router).to receive(:spoke_url_allowed?).and_return(true)

      router.send(:spoke_step3, {
                    spoke: 'order', action: 'call', needed: [], preset_params: {}, llm_body: nil
                  })

      expect(AiTools::SpokeRequest).to have_received(:build).with(
        anything,
        hash_including('phone_number' => '+60123456789', 'customer_phone' => '+60123456789')
      )
    end

    it 'fills the customer phone even when the spoke lists the placeholder with a blank value' do
      spoke_config['order']['parameters'] = { 'phone_number' => '' }
      spoke_config['order']['required_parameters'] = ['phone_number']
      router = router_with_phone('+60123456789')
      request = { method: 'GET', url: 'https://api.test/orders', headers: {}, body: nil }
      result = AiTools::SpokeRequest::Result.new(status: 200, data: {}, raw: '{}', bytes: 2, ms: 1)
      allow(AiTools::SpokeRequest).to receive(:build).and_return(request)
      allow(AiTools::SpokeRequest).to receive(:perform).and_return(result)
      allow(router).to receive(:spoke_url_allowed?).and_return(true)

      router.send(:spoke_step3, { spoke: 'order', action: 'call', needed: [], preset_params: {}, llm_body: nil })

      expect(AiTools::SpokeRequest).to have_received(:build).with(
        anything, hash_including('phone_number' => '+60123456789')
      )
    end

    it 'treats a parameter set to a phone placeholder as the customer phone, not a literal' do
      spoke_config['order']['parameters'] = { 'phone_number' => '{customer_phone}' }
      router = router_with_phone('+60123456789')
      request = { method: 'GET', url: 'https://api.test/orders', headers: {}, body: nil }
      result = AiTools::SpokeRequest::Result.new(status: 200, data: {}, raw: '{}', bytes: 2, ms: 1)
      allow(AiTools::SpokeRequest).to receive(:build).and_return(request)
      allow(AiTools::SpokeRequest).to receive(:perform).and_return(result)
      allow(router).to receive(:spoke_url_allowed?).and_return(true)

      router.send(:spoke_step3, { spoke: 'order', action: 'call', needed: [], preset_params: {}, llm_body: nil })

      expect(AiTools::SpokeRequest).to have_received(:build).with(
        anything, hash_including('phone_number' => '+60123456789')
      )
    end

    it 'asks only for blank required parameters and skips blank optional ones' do
      spoke_config['order']['api_template'] = "curl -X GET 'https://api.test/orders?id={id}&note={note}'"
      spoke_config['order']['parameters'] = { 'id' => '', 'note' => '' }
      spoke_config['order']['required_parameters'] = ['id']
      spoke_config['order']['ai_data_request_instruction'] = 'Ask for the order id'
      router = router_with_phone(nil)

      result = router.send(:spoke_step2, { pending: '', spoke: 'order', need_match: false, slash: false, args: nil })

      expect(result[:needed]).to eq(['id'])
      expect(result[:action]).to eq('extract')
    end

    it 'calls directly when only optional parameters are blank' do
      spoke_config['order']['api_template'] = "curl -X GET 'https://api.test/orders?note={note}'"
      spoke_config['order']['parameters'] = { 'note' => '' }
      router = router_with_phone(nil)

      result = router.send(:spoke_step2, { pending: '', spoke: 'order', need_match: false, slash: false, args: nil })

      expect(result[:needed]).to be_empty
      expect(result[:action]).to eq('call')
    end

    it 'keeps the phone placeholder as a required input when no phone is available' do
      router = router_with_phone(nil)

      result = router.send(:spoke_step2, {
                             pending: '', spoke: 'order', need_match: false, slash: false, args: nil
                           })

      expect(result[:needed]).to eq(['phone_number'])
      expect(result[:action]).to eq('extract')
    end

    it 'records only phone presence in the routing trace' do
      router = router_with_phone('+60123456789')

      expect(router.trace).to eq(customer_phone_present: true)
    end
  end

  describe '#spoke_prompt_entry' do
    it 'includes the name, description, and admin-owned AI intent' do
      entry = router.send(
        :spoke_prompt_entry, 'order_lookup',
        'description' => 'Look up an order', 'ai_intent_instruction' => 'Use when the customer asks about delivery'
      )

      expect(entry).to eq(
        "- order_lookup\n  AI intent: Use when the customer asks about delivery\n  API context: Look up an order"
      )
    end

    it 'does not repeat the description when it matches the intent' do
      entry = router.send(
        :spoke_prompt_entry, 'order_lookup',
        'description' => 'Use when the customer asks about delivery', 'ai_intent_instruction' => 'Use when the customer asks about delivery'
      )

      expect(entry).to eq("- order_lookup\n  AI intent: Use when the customer asks about delivery")
    end
  end

  describe 'ranked API spoke candidates' do
    let(:spoke_configs) do
      %w[orders refunds hours].index_with { |n| { 'description' => "#{n} api", 'ai_intent_instruction' => "Use when asking about #{n}" } }
    end
    let(:router) do
      described_class.new(account_id: 1, conversation_id: 1, inbox_id: 1, question: 'where is my parcel').tap do |instance|
        instance.instance_variable_set(:@cfg, { settings: {}, messages: {}, instructions: {}, global_vars: {}, spoke_configs: spoke_configs })
        instance.instance_variable_set(:@history, [])
        instance.instance_variable_set(:@intent_llm_body, { models: ['m'] })
        allow(instance).to receive_messages(load_pending_spoke: nil, spoke_limits: Ai::SpokeLimits::DEFAULTS)
      end
    end

    def ranked(names, direct: nil)
      Ai::SpokeRanker::Result.new(names: names, direct: direct, source: 'rerank', scores: {})
    end

    it 'keeps the JSON prompt when no ranking is available' do
      allow(router).to receive(:spoke_candidates).and_return(nil)

      prep = router.send(:spoke_prep)

      expect(prep[:labels]).to be_nil
      expect(prep[:match_body][:response_format]).to eq(type: 'json_object')
    end

    it 'offers only the ranked tools as numbered labels and parses the number reply' do
      allow(router).to receive(:spoke_candidates).and_return(ranked(%w[refunds orders]))

      prep = router.send(:spoke_prep)
      prompt = prep[:match_body][:messages].first[:content]

      expect(prep[:labels]).to eq(%w[refunds orders])
      expect(prompt).to include('1. refunds').and include('2. orders')
      expect(prompt).not_to include('hours')
      allow(router).to receive(:ask_spoke_match_llm).and_return('2')
      expect(router.send(:spoke_step2, prep)[:spoke]).to eq('orders')
    end

    it 'treats 0 or an out of range number as no match' do
      prep = { need_match: true, spoke: '', pending: '', labels: %w[refunds orders], match_body: {} }
      allow(router).to receive(:ask_spoke_match_llm).and_return('0')
      expect(router.send(:spoke_step2, prep)).to eq(spoke_engine: false)
      allow(router).to receive(:ask_spoke_match_llm).and_return('7')
      expect(router.send(:spoke_step2, prep)).to eq(spoke_engine: false)
    end

    it 'routes straight to a clear reranker winner without calling the LLM' do
      allow(router).to receive(:spoke_candidates).and_return(ranked(%w[orders refunds], direct: 'orders'))

      expect(router.send(:spoke_prep)).to eq(need_match: false, spoke: 'orders', pending: '')
    end
  end

  describe 'destructive confirmation' do
    it 'requires confirmation for a flagged non-DELETE operation without memory' do
      router.instance_variable_set(:@cfg, { spoke_configs: { 'remove' => { 'is_destructive' => true } } })
      s2 = { spoke: 'remove', needed: [], optional: [] }

      expect(router.send(:confirmation_required?, s2, { method: 'POST' }, {}, {}, {}, {}, {})).to be(true)
    end

    it 'requires confirmation for DELETE even when the flag is false and memory is unavailable' do
      router.instance_variable_set(:@cfg, { spoke_configs: { 'delete' => { 'is_destructive' => false } } })
      s2 = { spoke: 'delete', needed: [], optional: [] }

      expect(router.send(:confirmation_required?, s2, { method: 'DELETE' }, {}, {}, {}, {}, {})).to be(true)
    end
  end

  describe 'optional API parameters' do
    let(:spoke_config) do
      { 'update' => { 'name' => 'update', 'description' => 'Update an item', 'required_parameters' => ['item_id'],
                      'parameters' => { 'item_id' => '', 'price' => '', 'note' => '', 'phone_number' => '' },
                      'api_template' => "curl -X PATCH 'https://api.test/items/{item_id}' -d '{\"price\": {price}, \"note\": \"{note}\"}'",
                      'ai_data_request_instruction' => 'Ask for the item ID. Ask what to change if nothing was given.' } }
    end
    let(:router) do
      described_class.new(account_id: 1, conversation_id: 1, inbox_id: 1, question: 'update item 5').tap do |instance|
        instance.instance_variable_set(:@cfg, { settings: {}, messages: {}, instructions: {}, global_vars: {}, spoke_configs: spoke_config })
        instance.instance_variable_set(:@history, [])
        instance.instance_variable_set(:@intent_llm_body, { models: ['m'] })
        allow(instance).to receive(:spoke_limits).and_return(Ai::SpokeLimits::DEFAULTS)
      end
    end

    def step3(reply, pending: true)
      allow(router).to receive(:ask_spoke_llm).and_return(reply)
      prep = { pending: pending ? 'update' : '', spoke: 'update', need_match: false, slash: false, args: nil }
      s2 = router.send(:spoke_step2, prep)
      [s2, router.send(:spoke_step3, s2)]
    end

    it 'offers the blank optional fields (never the phone) to the extractor' do
      s2, = step3('{}')

      expect(s2[:needed]).to eq(['item_id'])
      expect(s2[:optional]).to contain_exactly('price', 'note')
      expect(s2[:llm_body][:messages].first[:content]).to include('Optional parameters: price, note')
    end

    it 'asks for the optional fields once when the guidance says so and none were given' do
      _, result = step3('{"params":{"item_id":"5"},"missing":[],"ask_optional":true,"ask":"What would you like to change?"}')

      expect(result).to include(reply: 'Which field would you like to change: price, note?', pending_op: 'set')
    end

    it 'asks for the value when the customer replies with only a field name' do
      router.instance_variable_set(:@question, 'price')

      _, result = step3('{"params":{"item_id":"5"},"ask_optional":false}')

      expect(result).to include(reply: 'What price should I set?', pending_op: 'set')
    end

    it 'maps a bare value to the field the previous question asked for' do
      allow(router).to receive_messages(spoke_url_allowed?: true)
      allow(AiTools::SpokeRequest).to receive(:perform).and_return(AiTools::SpokeRequest::Result.new(status: 200, data: { 'ok' => true }, raw: '{}'))
      router.instance_variable_set(:@history, [{ 'role' => 'assistant', 'content' => 'What price should I set?' }])
      router.instance_variable_set(:@question, '222')

      _, result = step3('{"params":{"item_id":"5"},"ask_optional":false}')

      expect(result[:pending_op]).to eq('clear')
      expect(AiTools::SpokeRequest).to have_received(:perform) do |request, **|
        expect(JSON.parse(request[:body])).to eq('price' => 222)
      end
    end


    it 'does not ask again once an optional value is given and keeps it in the call' do
      allow(router).to receive_messages(spoke_url_allowed?: true)
      allow(AiTools::SpokeRequest).to receive(:perform).and_return(AiTools::SpokeRequest::Result.new(status: 200, data: { 'ok' => true }, raw: '{}'))

      _, result = step3('{"params":{"item_id":"5","price":"9.5","junk":"x"},"ask_optional":true,"ask":"More?"}')

      expect(result[:pending_op]).to eq('clear')
      expect(AiTools::SpokeRequest).to have_received(:perform) { |request, **| expect(JSON.parse(request[:body])).to eq('price' => 9.5) }
    end

    it 'keeps explicit optional values when the model returns only the required parameter' do
      allow(router).to receive_messages(spoke_url_allowed?: true)
      allow(AiTools::SpokeRequest).to receive(:perform).and_return(AiTools::SpokeRequest::Result.new(status: 200, data: { 'ok' => true }, raw: '{}'))
      router.instance_variable_set(:@question, 'price=12, note="updated"')

      _, result = step3('{"params":{"item_id":"5"},"ask_optional":false}')

      expect(result[:pending_op]).to eq('clear')
      expect(AiTools::SpokeRequest).to have_received(:perform) do |request, **|
        expect(JSON.parse(request[:body])).to eq('price' => 12, 'note' => 'updated')
      end
    end

    it 'does not call the API when no optional update value was provided' do
      allow(router).to receive_messages(spoke_url_allowed?: true)
      allow(AiTools::SpokeRequest).to receive(:perform)

      _, result = step3('{"params":{"item_id":"5"},"ask_optional":false}')

      expect(result).to include(pending_op: 'set', reply: 'Which field would you like to change: price, note?')
      expect(AiTools::SpokeRequest).not_to have_received(:perform)
    end

    it 'does not reuse optional values from an earlier update turn' do
      allow(router).to receive_messages(spoke_url_allowed?: true)
      allow(AiTools::SpokeRequest).to receive(:perform)
      router.instance_variable_set(:@history, [{ 'role' => 'user', 'content' => 'update item 5, price=3' }])

      _, result = step3('{"params":{"item_id":"5"},"ask_optional":false}')

      expect(result).to include(pending_op: 'set', reply: 'Which field would you like to change: price, note?')
      expect(AiTools::SpokeRequest).not_to have_received(:perform)
    end


    it 'requires confirmation when a write uses a remembered record ID' do
      memory = instance_double(Ai::SpokeMemory, enabled?: true, required_ids: { 'item_id' => '5' },
                                              store_pending_action: true, context_hint: '')
      router.instance_variable_set(:@spoke_memory, memory)
      router.instance_variable_set(:@question, 'update item price=3')
      allow(router).to receive_messages(spoke_url_allowed?: true)
      allow(router).to receive(:ask_spoke_llm).and_return(
        '{"params":{"item_id":"5"},"ask_optional":false}',
        'Do you want to update item 5 with price 3? Reply yes or no.'
      )
      allow(AiTools::SpokeRequest).to receive(:perform)

      s2 = router.send(:spoke_step2, { pending: '', spoke: 'update', need_match: false, slash: false, args: nil })
      result = router.send(:spoke_step3, s2)

      expect(result[:reply]).to eq('Do you want to update item 5 with price 3? Reply yes or no.')
      expect(result[:reply]).not_to include('PATCH')
      expect(result[:reply]).not_to include('patch__')
      expect(memory).to have_received(:store_pending_action)
      expect(AiTools::SpokeRequest).not_to have_received(:perform)
    end

    it 'does not stage a pending action when confirmation wording cannot be generated' do
      memory = instance_double(Ai::SpokeMemory, enabled?: true, required_ids: { 'item_id' => '5' },
                                              store_pending_action: true, context_hint: '')
      router.instance_variable_set(:@spoke_memory, memory)
      router.instance_variable_set(:@question, 'update item price=3')
      allow(router).to receive_messages(spoke_url_allowed?: true)
      allow(router).to receive(:ask_spoke_llm).and_return('{"params":{"item_id":"5"},"ask_optional":false}')
      allow(AiTools::SpokeRequest).to receive(:perform)

      s2 = router.send(:spoke_step2, { pending: '', spoke: 'update', need_match: false, slash: false, args: nil })
      result = router.send(:spoke_step3, s2)

      expect(result[:reply]).to eq('Sorry, this service is not available.')
      expect(memory).not_to have_received(:store_pending_action)
      expect(AiTools::SpokeRequest).not_to have_received(:perform)
    end

    it 'uses the LLM wording for the confirmation question' do
      memory = instance_double(Ai::SpokeMemory, enabled?: true, required_ids: { 'item_id' => '5' },
                                              store_pending_action: true, context_hint: '')
      router.instance_variable_set(:@spoke_memory, memory)
      router.instance_variable_set(:@question, 'update item price=3')
      allow(router).to receive_messages(spoke_url_allowed?: true)
      allow(AiTools::SpokeRequest).to receive(:perform)
      replies = ['{"params":{"item_id":"5"},"ask_optional":false}',
                 'Do you want to update item 5 with price 3? Reply yes or no.']
      prompts = []
      allow(router).to receive(:ask_spoke_llm) do |prompt|
        prompts << prompt
        replies.shift
      end

      s2 = router.send(:spoke_step2, { pending: '', spoke: 'update', need_match: false, slash: false, args: nil })
      result = router.send(:spoke_step3, s2)

      expect(result[:reply]).to eq('Do you want to update item 5 with price 3? Reply yes or no.')
      prompt = prompts.last[:messages].last[:content]
      expect(prompt).to include('Pending action', 'Record: 5', 'Changed fields:')
      expect(prompt).not_to include('patch__')
      expect(AiTools::SpokeRequest).not_to have_received(:perform)
    end

    it 'parses a JSON confirmation question from the LLM' do
      message = router.send(:confirmation_question_from, '{"question":"Update item 5? Reply yes or no."}')

      expect(message).to eq('Update item 5? Reply yes or no.')
    end

    it 'turns an internal tool key into a natural resource name' do
      action = { 'spoke' => 'patch__api_v1_items_item_id', 'method' => 'PATCH',
                 'params' => { 'item_id' => '5', 'active' => true }, 'record_id' => '5' }

      subject = router.send(:confirmation_subject, action)

      expect(subject).to eq('item')
    end

    it 'accepts localized yes and no replies' do
      router.instance_variable_set(:@question, "\u662F")
      expect(router.send(:confirmation_reply?)).to be(true)
      router.instance_variable_set(:@question, "\u5426")
      expect(router.send(:denial_reply?)).to be(true)
    end

    it 'executes a confirmed pending write once' do
      memory = instance_double(Ai::SpokeMemory, enabled?: true, clear_pending_action: true, remember: true,
                                              required_ids: {}, context_hint: '')
      router.instance_variable_set(:@spoke_memory, memory)
      router.instance_variable_set(:@dry_run, true)
      router.instance_variable_set(:@question, 'yes')
      allow(router).to receive_messages(spoke_url_allowed?: true)
      allow(AiTools::SpokeRequest).to receive(:perform).and_return(AiTools::SpokeRequest::Result.new(status: 200, data: { 'id' => '5' }, raw: '{}'))

      action = { 'spoke' => 'update', 'method' => 'PATCH', 'params' => { 'item_id' => '5', 'price' => 3 } }
      result = router.send(:handle_pending_action, action)

      expect(result[:reply]).to be_present
      expect(memory).to have_received(:clear_pending_action)
      expect(AiTools::SpokeRequest).to have_received(:perform)
    end


    it 'reuses the latest record ID from recent conversation history' do
      item_id = '783cc4bf-67e6-48a8-879b-9a377b9bd024'
      router.instance_variable_set(:@history, [{ 'role' => 'user', 'content' => "update item #{item_id}, price=3" }])

      expect(router.send(:recent_id_params, ['item_id'])).to eq('item_id' => item_id)
      expect(router.send(:recent_id_hint)).to include(item_id)
    end
  end
end
