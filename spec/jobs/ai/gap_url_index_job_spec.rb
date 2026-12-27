require 'rails_helper'

RSpec.describe Ai::GapUrlIndexJob do
  let(:account) { create(:account) }
  let(:source) do
    AiToolsRagSource.create!(account: account, name: 'Gap fix: RON', is_active: true,
                         default_value: { 'type' => 'rag_site', 'source_type' => 'url', 'url' => 'https://example.com/ron', 'enabled' => true })
  end
  let(:record) do
    AiToolsAiUnansweredQuery.create!(account: account, question: 'What is RON?', question_normalized: 'what is ron?',
                                 reason: 'no_context', fix_status: 'approved',
                                 ai_analysis: { 'approved_source_id' => source.id })
  end

  it 'indexes only the gap URL source and then verifies the question' do
    expect(Ai::RagIndexer).to receive(:index_url_source).with(account, source).and_return(true)
    expect(AiTools::RagIndexer).not_to receive(:new)

    expect { described_class.perform_now(record.id) }
      .to have_enqueued_job(Ai::GapFixIndexJob).with(record.id, index_faq: false)
  end

  it 'waits while a full re-index run is active' do
    AiToolsRagRun.create!(account_id: account.id, status: 'running', started_at: Time.current)
    expect(Ai::RagIndexer).not_to receive(:index_url_source)

    expect { described_class.perform_now(record.id) }.to have_enqueued_job(described_class).with(record.id, 1)
  end

  it 'gives up with a recorded error after too many attempts' do
    AiToolsRagRun.create!(account_id: account.id, status: 'paused', started_at: Time.current)

    described_class.perform_now(record.id, described_class::MAX_ATTEMPTS)

    expect(record.reload.ai_analysis.dig('verification', 'passed')).to be(false)
  end

  it 'records the failure when the URL cannot be indexed' do
    allow(Ai::RagIndexer).to receive(:index_url_source).and_raise('URL source returned HTTP 404')

    described_class.perform_now(record.id)

    expect(record.reload.ai_analysis.dig('verification', 'error')).to include('HTTP 404')
  end
end
