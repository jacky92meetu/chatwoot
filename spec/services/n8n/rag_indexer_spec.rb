require 'rails_helper'

RSpec.describe N8n::RagIndexer do
  let(:account) { create(:account) }
  let(:source) do
    N8nHubConfig.create!(
      account: account, config_type: 'rag_site', name: 'main_site',
      default_value: { 'type' => 'rag_site', 'url' => 'https://example.com', 'enabled' => true },
      is_active: true
    )
  end

  before do
    source
    N8nTenantRoute.create!(
      account_id: account.id, chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token', agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000', is_active: true
    )
    allow(Ai::RagIndexJob).to receive(:perform_later)
  end

  it 'resumes a paused run instead of creating a new one' do
    paused = N8nRagRun.create!(
      account: account, status: 'paused', started_at: 1.minute.ago,
      paused_at: Time.current, pause_reason: 'out_of_credits', pending_pages: 2
    )

    result = described_class.new(account, nil).start!

    expect(result.id).to eq(paused.id)
    expect(paused.reload).to have_attributes(status: 'running', paused_at: nil, pause_reason: nil)
    expect(Ai::RagIndexJob).to have_received(:perform_later).with(account.id, paused.id)
  end

  describe 'wait time between runs' do
    before { N8nRagRun.create!(account: account, status: 'success', started_at: 3.minutes.ago, finished_at: 2.minutes.ago) }

    it 'blocks a new run inside the default 5 minutes' do
      expect { described_class.new(account, nil).start! }.to raise_error(N8n::RagIndexer::Error, /Please wait/)
    end

    it 'uses the superadmin wait time' do
      Ai::ReindexCooldown.update!(account.id, 2)

      expect(described_class.new(account, nil).start!).to be_a(N8nRagRun)
    end
  end
end
