require 'rails_helper'

RSpec.describe Ai::RagIndexer do
  let(:account) { create(:account) }
  let(:run) do
    N8nRagRun.create!(
      account: account,
      status: 'running',
      started_at: Time.current
    )
  end
  let(:indexer) { described_class.new(account, run) }

  before do
    N8nTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
    allow(indexer).to receive(:update_progress)
    allow(indexer).to receive(:crawl_sites).and_return([])
    allow(indexer).to receive(:build_page_records).and_return([])
    allow(indexer).to receive(:log_failure)
    allow(indexer).to receive(:post_failure)
  end

  it 'consumes the re-index quota before crawling' do
    expect(N8n::RagReindexQuota).to receive(:consume_for_run!)
      .with(account_id: account.id, run: run, sources: [])
      .ordered
    expect(indexer).to receive(:crawl_sites).ordered.and_return([])

    expect { indexer.perform }.to raise_error(RuntimeError, /No page content extracted/)
  end

  it 'does not crawl when the re-index quota is exhausted' do
    allow(N8n::RagReindexQuota).to receive(:consume_for_run!)
      .and_raise(N8n::Limits::LimitError, 'limit reached')
    expect(indexer).not_to receive(:crawl_sites)

    expect { indexer.perform }.to raise_error(N8n::Limits::LimitError, 'limit reached')
  end
end
