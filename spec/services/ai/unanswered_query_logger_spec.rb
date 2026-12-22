require 'rails_helper'

RSpec.describe Ai::UnansweredQueryLogger do
  let(:account) { create(:account) }
  let(:attributes) do
    {
      account_id: account.id,
      conversation_id: 42,
      inbox_id: 7,
      source_message_id: 99,
      question: 'What is RON?',
      reason: 'no_context',
      outcome: 'fallback_reply',
      intent: 'support',
      route: 'rag',
      source: 'ai_tools-rag',
      model: 'deepseek/test',
      attempts: 3,
      context_count: 0,
      rag_sources: ['https://example.test/ron'],
      handoff_requested: true
    }
  end

  it 'stores the origin and skips duplicate open playground gaps' do
    playground = attributes.merge(origin: 'playground', conversation_id: nil, inbox_id: nil, source_message_id: nil)

    expect { 2.times { described_class.log!(playground) } }.to change(AiToolsAiUnansweredQuery, :count).by(1)
    expect(AiToolsAiUnansweredQuery.last.origin).to eq('playground')
  end

  it 'defaults the origin to conversation' do
    described_class.log!(attributes)

    expect(AiToolsAiUnansweredQuery.last.origin).to eq('conversation')
  end

  it 'persists the answer gap' do
    expect { described_class.log!(attributes) }.to change(AiToolsAiUnansweredQuery, :count).by(1)

    record = AiToolsAiUnansweredQuery.last
    expect(record).to have_attributes(
      account_id: account.id,
      question: 'What is RON?',
      question_normalized: 'what is ron?',
      reason: 'no_context',
      outcome: 'fallback_reply',
      attempts: 3,
      context_count: 0,
      rag_sources: ['https://example.test/ron'],
      handoff_requested: true
    )
  end

  it 'does not create duplicates for the same source message' do
    described_class.log!(attributes)

    expect { described_class.log!(attributes.merge(question: 'A retry')) }
      .not_to change(AiToolsAiUnansweredQuery, :count)
  end

  it 'ignores blank questions' do
    expect { described_class.log!(attributes.merge(question: ' ')) }
      .not_to change(AiToolsAiUnansweredQuery, :count)
  end
end
