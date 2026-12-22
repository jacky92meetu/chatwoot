require 'rails_helper'

RSpec.describe Ai::GapFixReverter do
  let(:account) { create(:account) }
  let(:record) do
    AiToolsAiUnansweredQuery.create!(account: account, conversation_id: 1, inbox_id: 1, question: 'What is RON?',
                                 question_normalized: 'what is ron?', reason: 'no_context', status: 'open')
  end

  def approve(attrs)
    record.update!(fix_status: 'approved', fix_approved_at: 1.minute.ago, ai_analysis: { 'verdict' => 'missing' }.merge(attrs))
  end

  it 'removes the keyword and deletes a rule that becomes empty' do
    rule = AiToolsAiIntentRule.create!(account_id: account.id, name: 'ron_rule', keywords: ['ron'], reply: 'x')
    approve('approved_keyword' => 'ron', 'approved_rule' => 'ron_rule')

    described_class.new(record).call

    expect(AiToolsAiIntentRule.exists?(rule.id)).to be(false)
    expect(record.reload.fix_status).to eq('ready')
    expect(record.ai_analysis).not_to include('approved_keyword')
  end

  it 'removes all approved keywords from a rule' do
    rule = AiToolsAiIntentRule.create!(account_id: account.id, name: 'hours_rule', keywords: %w[open closing holiday], reply: 'x')
    approve('approved_keywords' => %w[open closing], 'approved_keyword' => 'open', 'approved_rule' => 'hours_rule')

    described_class.new(record).call

    expect(rule.reload.keywords).to eq(['holiday'])
    expect(record.reload.ai_analysis).not_to include('approved_keywords', 'approved_keyword')
  end

  it 'keeps the consumed analysis, test and credit counts' do
    AiToolsAiGapAnalysisRun.create!(account_id: account.id, query_id: record.id)
    approve('approved_keyword' => 'ron', 'approved_rule' => 'ron_rule', 'faq_tests' => 2, 'draft_tests' => 1, 'spoke_tests' => 3)
    record.update!(fix_analysis_count: 2, fix_credits_charged: 5)

    described_class.new(record).call

    record.reload
    expect(record.ai_analysis).to include('faq_tests' => 2, 'draft_tests' => 1, 'spoke_tests' => 3)
    expect([record.fix_analysis_count, record.fix_credits_charged]).to eq([2, 5])
    expect(AiToolsAiGapAnalysisRun.where(account_id: account.id).count).to eq(1)
    allow(Ai::GapSettings).to receive(:for).and_return('maxAnalysesPerQuestion' => 2)
    expect(record.analysis_allowed?).to be(false)
  end

  it 'removes only the approved entry from the FAQ source and reopens a resolved gap' do
    config = { 'source_type' => 'file', 'source_key' => 'file://legacy' }
    source = AiToolsRagSource.create!(account_id: account.id, name: Ai::GapFaqWriter::SOURCE_NAME, default_value: config, value: config)
    source.create_rag_file!(account_id: account.id, filename: 'f.md', content_type: 'text/markdown', byte_size: 1,
                            content: "## Other\nStays.\n\n## What is RON?\nFuel.")
    approve('approved_question' => 'What is RON?', 'approved_answer' => 'Fuel.')
    record.update!(status: 'resolved', resolved_at: Time.current)

    described_class.new(record).call

    expect(source.reload.rag_file.content).to eq("## Other\nStays.")
    expect(record.reload.status).to eq('open')
  end

  it 'destroys a per-record FAQ entry and its indexed chunks' do
    Ai::GapFaqWriter.new(record, user: nil, question: 'What is RON?', answer: 'Fuel.', manual: true).call
    allow(Ai::RagIndexer).to receive(:cleanup_file)

    described_class.new(record.reload).call

    expect(AiToolsAiGapFaqEntry.where(account_id: account.id)).to be_empty
    expect(Ai::RagIndexer).to have_received(:cleanup_file).with(account.id, %r{\Afile://.+#page=\d+\z})
    expect(record.reload.fix_status).to be_nil
  end

  it 'removes the URL source of a fix approved before sources were recorded' do
    config = { 'source_type' => 'url', 'url' => 'https://example.com/p', 'source_key' => 'https://example.com/p' }
    source = AiToolsRagSource.create!(account_id: account.id, name: 'Gap fix: example.com/p-ab12', default_value: config, value: config)
    approve('approved_url' => 'https://example.com/p', 'approved_answer' => '')

    described_class.new(record).call

    expect(AiToolsRagSource.exists?(source.id)).to be(false)
  end

  it 'refuses gaps that are not approved' do
    expect { described_class.new(record).call }.to raise_error(described_class::Error)
  end
end
