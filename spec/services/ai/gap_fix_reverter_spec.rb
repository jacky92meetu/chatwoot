require 'rails_helper'

RSpec.describe Ai::GapFixReverter do
  let(:account) { create(:account) }
  let(:record) do
    N8nAiUnansweredQuery.create!(account: account, conversation_id: 1, inbox_id: 1, question: 'What is RON?',
                                 question_normalized: 'what is ron?', reason: 'no_context', status: 'open')
  end

  def approve(attrs)
    record.update!(fix_status: 'approved', fix_approved_at: 1.minute.ago, ai_analysis: { 'verdict' => 'missing' }.merge(attrs))
  end

  it 'removes the keyword and deletes a rule that becomes empty' do
    rule = N8nAiIntentRule.create!(account_id: account.id, name: 'ron_rule', keywords: ['ron'], reply: 'x')
    approve('approved_keyword' => 'ron', 'approved_rule' => 'ron_rule')

    described_class.new(record).call

    expect(N8nAiIntentRule.exists?(rule.id)).to be(false)
    expect(record.reload.fix_status).to eq('ready')
    expect(record.ai_analysis).not_to include('approved_keyword')
  end

  it 'removes only the approved entry from the FAQ source and reopens a resolved gap' do
    source = Ai::GapFaqWriter.new(record, user: nil, question: 'What is RON?', answer: 'Fuel.', manual: true).send(:faq_source)
    source.create_rag_file!(account_id: account.id, filename: 'f.md', content_type: 'text/markdown', byte_size: 1,
                            content: "## Other\nStays.\n\n## What is RON?\nFuel.")
    approve('approved_question' => 'What is RON?', 'approved_answer' => 'Fuel.')
    record.update!(status: 'resolved', resolved_at: Time.current)

    described_class.new(record).call

    expect(source.reload.rag_file.content).to eq("## Other\nStays.")
    expect(record.reload.status).to eq('open')
  end

  it 'removes the URL source of a fix approved before sources were recorded' do
    config = { 'source_type' => 'url', 'url' => 'https://example.com/p', 'source_key' => 'https://example.com/p' }
    source = N8nRagSource.create!(account_id: account.id, name: 'Gap fix: example.com/p-ab12', default_value: config, value: config)
    approve('approved_url' => 'https://example.com/p', 'approved_answer' => '')

    described_class.new(record).call

    expect(N8nRagSource.exists?(source.id)).to be(false)
  end

  it 'refuses gaps that are not approved' do
    expect { described_class.new(record).call }.to raise_error(described_class::Error)
  end
end
