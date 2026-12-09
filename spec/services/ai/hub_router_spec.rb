require 'rails_helper'

RSpec.describe Ai::HubRouter do
  let(:chatwoot) do
    instance_double(Ai::ChatwootClient, send_message: true, toggle_status: true, set_custom_attributes: true)
  end

  let(:router) do
    described_class.new(account_id: 1, conversation_id: 1, inbox_id: 1, question: 'hi').tap do |instance|
      instance.instance_variable_set(:@cfg, { ai_show_name: 'Melorita', settings: {}, messages: {}, n8n_rag: {}, instructions: {} })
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
    allow(N8n::AiQuota).to receive(:consume!).and_return({ ok: true, mode: 'cycle', remaining: 10 })
    allow(N8n::AiQuota).to receive(:exhausted_message).and_return('No AI credits left.')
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

      router.send(:cache_rag_result, { reply: 'x', source: 'n8n-rag' })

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

    it 'redacts through PII Guard when the account enabled it' do
      router.instance_variable_set(:@cfg, router.instance_variable_get(:@cfg).merge(settings: { 'piiGuardEnabled' => true }))

      expect(router.send(:scrub_pii, 'My email is a@b.com')).to eq('My email is [EMAIL]')
    end
  end

  describe '#finish' do
    it 'sends the reply prefixed with the configured showName' do
      router.send(:finish, result)

      expect(chatwoot).to have_received(:send_message).with(1, 1, "Melorita\nHello there", private: false, in_reply_to: nil)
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

      expect(N8n::AiQuota).to have_received(:consume!).with(1, reference: { type: 'message', id: 99 })
    end

    it 'sends the exhausted message instead of the AI answer when the quota cannot be consumed' do
      allow(N8n::AiQuota).to receive(:consume!).and_return({ ok: false, mode: 'credit', remaining: 0 })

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

      expect(chatwoot).to have_received(:send_message).with(1, 1, "Melorita\nHello there", private: false, in_reply_to: 99)
    end

    it 'records an unanswered fallback reply' do
      allow(Ai::UnansweredQueryLogger).to receive(:log!)
      router.instance_variable_set(:@question, 'hi')
      router.instance_variable_set(:@unanswered, {
                                     reason: 'model_no_answer', attempts: 1,
                                     context_count: 0, rag_sources: [], handoff_requested: true
                                   })

      router.send(:finish, result.merge(source: 'n8n-rag'))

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
      expect(N8n::AiQuota).not_to have_received(:consume!)
      expect(chatwoot).not_to have_received(:send_message)
    end

    it 'records a knowledge gap blocked by quota' do
      allow(Ai::UnansweredQueryLogger).to receive(:log!)
      allow(N8n::AiQuota).to receive(:consume!).and_return({ ok: false, mode: 'credit', remaining: 0 })
      router.instance_variable_set(:@unanswered, { reason: 'no_docs', attempts: 1 })

      router.send(:finish, result)

      expect(Ai::UnansweredQueryLogger).to have_received(:log!)
        .with(hash_including(reason: 'no_docs', outcome: 'quota_blocked'))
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
  end
  describe '#rag_search_query' do
    it 'uses the keyword rule name and description instead of the message' do
      router.instance_variable_set(:@intent_source, 'keyword')
      router.instance_variable_set(:@keyword_intent, 'salary_enquiry')
      allow(router).to receive(:intents).and_return([{ 'name' => 'salary_enquiry', 'description' => 'Salary and pay questions' }])

      expect(router.send(:rag_search_query)).to eq('salary enquiry: Salary and pay questions')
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
          messages: {}, n8n_rag: {}, instructions: {}, spokes: {},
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
      result = N8n::SpokeRequest::Result.new(status: 200, data: {}, raw: '{}', bytes: 2, ms: 1)
      allow(N8n::SpokeRequest).to receive(:build).and_return(request)
      allow(N8n::SpokeRequest).to receive(:perform).and_return(result)
      allow(router).to receive(:spoke_url_allowed?).and_return(true)

      router.send(:spoke_step3, {
                   spoke: 'order', action: 'call', needed: [], preset_params: {}, llm_body: nil
                 })

      expect(N8n::SpokeRequest).to have_received(:build).with(
        anything,
        hash_including('phone_number' => '+60123456789', 'customer_phone' => '+60123456789')
      )
    end

    it 'fills the customer phone even when the spoke lists the placeholder with a blank value' do
      spoke_config['order']['parameters'] = { 'phone_number' => '' }
      spoke_config['order']['required_parameters'] = ['phone_number']
      router = router_with_phone('+60123456789')
      request = { method: 'GET', url: 'https://api.test/orders', headers: {}, body: nil }
      result = N8n::SpokeRequest::Result.new(status: 200, data: {}, raw: '{}', bytes: 2, ms: 1)
      allow(N8n::SpokeRequest).to receive(:build).and_return(request)
      allow(N8n::SpokeRequest).to receive(:perform).and_return(result)
      allow(router).to receive(:spoke_url_allowed?).and_return(true)

      router.send(:spoke_step3, { spoke: 'order', action: 'call', needed: [], preset_params: {}, llm_body: nil })

      expect(N8n::SpokeRequest).to have_received(:build).with(
        anything, hash_including('phone_number' => '+60123456789')
      )
    end

    it 'treats a parameter set to a phone placeholder as the customer phone, not a literal' do
      spoke_config['order']['parameters'] = { 'phone_number' => '{customer_phone}' }
      router = router_with_phone('+60123456789')
      request = { method: 'GET', url: 'https://api.test/orders', headers: {}, body: nil }
      result = N8n::SpokeRequest::Result.new(status: 200, data: {}, raw: '{}', bytes: 2, ms: 1)
      allow(N8n::SpokeRequest).to receive(:build).and_return(request)
      allow(N8n::SpokeRequest).to receive(:perform).and_return(result)
      allow(router).to receive(:spoke_url_allowed?).and_return(true)

      router.send(:spoke_step3, { spoke: 'order', action: 'call', needed: [], preset_params: {}, llm_body: nil })

      expect(N8n::SpokeRequest).to have_received(:build).with(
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
        "- order_lookup\n  Description: Look up an order\n  AI intent: Use when the customer asks about delivery"
      )
    end
  end
end
