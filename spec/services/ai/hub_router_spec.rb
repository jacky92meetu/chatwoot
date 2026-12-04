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
  end
end
