require 'rails_helper'

RSpec.describe Ai::GapClusterer do
  let(:account) { create(:account) }

  it 'returns the nearest open questions with the same embedding signature' do
    target = AiToolsAiUnansweredQuery.create!(
      account: account, question: 'How can I pay?', question_normalized: 'how can i pay?',
      reason: 'no_context', question_embedding: [1.0, 0.0], question_embedding_signature: 'model-a'
    )
    similar = AiToolsAiUnansweredQuery.create!(
      account: account, question: 'What payment methods are supported?', question_normalized: 'what payment methods are supported?',
      reason: 'no_context', question_embedding: [0.98, 0.02], question_embedding_signature: 'model-a'
    )
    AiToolsAiUnansweredQuery.create!(
      account: account, question: 'Where are you located?', question_normalized: 'where are you located?',
      reason: 'no_context', question_embedding: [0.0, 1.0], question_embedding_signature: 'model-a'
    )
    AiToolsAiUnansweredQuery.create!(
      account: account, question: 'How may I pay?', question_normalized: 'how may i pay?',
      reason: 'no_context', question_embedding: [1.0, 0.0], question_embedding_signature: 'model-b'
    )

    result = described_class.new(account.id).similar_to(target)

    expect(result.pluck('id')).to eq([similar.id])
    expect(result.first['similarity']).to be_within(0.001).of(1.0)
  end

  it 'does not cluster resolved gaps' do
    target = AiToolsAiUnansweredQuery.create!(
      account: account, question: 'How can I pay?', question_normalized: 'how can i pay?',
      reason: 'no_context', question_embedding: [1.0, 0.0], question_embedding_signature: 'model-a'
    )
    resolved = AiToolsAiUnansweredQuery.create!(
      account: account, question: 'What payment methods are supported?', question_normalized: 'what payment methods are supported?',
      reason: 'no_context', status: 'resolved', question_embedding: [0.98, 0.02],
      question_embedding_signature: 'model-a'
    )

    expect(described_class.new(account.id).similar_to(target)).not_to include(hash_including('id' => resolved.id))
  end

  it 'keeps the candidate limit independent for each embedding signature' do
    target_a = AiToolsAiUnansweredQuery.create!(
      account: account, question: 'How do I pay?', question_normalized: 'how do i pay?',
      reason: 'no_context', question_embedding: [1.0, 0.0], question_embedding_signature: 'model-a',
      created_at: 1.day.ago
    )
    similar_a = AiToolsAiUnansweredQuery.create!(
      account: account, question: 'What payment methods can I use?', question_normalized: 'what payment methods can i use?',
      reason: 'no_context', question_embedding: [0.99, 0.01], question_embedding_signature: 'model-a',
      created_at: 2.days.ago
    )
    target_b = AiToolsAiUnansweredQuery.create!(
      account: account, question: 'Where are you located?', question_normalized: 'where are you located?',
      reason: 'no_context', question_embedding: [0.0, 1.0], question_embedding_signature: 'model-b',
      created_at: 1.hour.ago
    )
    200.times do |index|
      AiToolsAiUnansweredQuery.create!(
        account: account, question: "Question #{index}", question_normalized: "question #{index}",
        reason: 'no_context', question_embedding: [0.0, 1.0], question_embedding_signature: 'model-b',
        created_at: Time.current + index.seconds
      )
    end

    matches = described_class.new(account.id).similar_for([target_a, target_b])

    expect(matches.fetch(target_a.id).pluck('id')).to eq([similar_a.id])
  end
end
