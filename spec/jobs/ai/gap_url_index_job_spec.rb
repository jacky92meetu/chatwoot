require 'rails_helper'

RSpec.describe Ai::GapUrlIndexJob do
  let(:account) { create(:account) }
  let(:record) do
    N8nAiUnansweredQuery.create!(account: account, question: 'What is RON?', question_normalized: 'what is ron?',
                                 reason: 'no_context', fix_status: 'approved')
  end
  let(:indexer) { instance_double(N8n::RagIndexer) }

  before { allow(N8n::RagIndexer).to receive(:new).and_return(indexer) }

  it 'starts a re-index run and then polls it' do
    run = N8nRagRun.create!(account_id: account.id, status: 'running', started_at: Time.current)
    allow(indexer).to receive(:start!).and_return(run)

    expect { described_class.perform_now(record.id) }.to have_enqueued_job(described_class).with(record.id, run.id, 0)
  end

  it 'retries later while another run is active' do
    allow(indexer).to receive(:start!).and_raise(N8n::RagIndexer::Error.new('busy', status: :conflict))

    expect { described_class.perform_now(record.id) }.to have_enqueued_job(described_class).with(record.id, nil, 1)
  end

  it 'gives up with a recorded error after too many attempts' do
    allow(indexer).to receive(:start!).and_raise(N8n::RagIndexer::Error.new('busy', status: :conflict))

    described_class.perform_now(record.id, nil, described_class::MAX_START_ATTEMPTS)

    expect(record.reload.ai_analysis.dig('verification', 'error')).to eq('busy')
  end

  it 'verifies the question once the run succeeded, without re-indexing the FAQ file' do
    run = N8nRagRun.create!(account_id: account.id, status: 'success', started_at: Time.current)

    expect { described_class.perform_now(record.id, run.id, 0) }.to have_enqueued_job(Ai::GapFixIndexJob).with(record.id, false)
  end

  it 'records the failure when the run failed' do
    run = N8nRagRun.create!(account_id: account.id, status: 'failed', started_at: Time.current, error: 'crawl failed')

    described_class.perform_now(record.id, run.id, 0)

    expect(record.reload.ai_analysis.dig('verification', 'error')).to eq('crawl failed')
  end
end
