require 'rails_helper'

RSpec.describe N8n::Limits do
  let(:account) { create(:account) }
  let!(:source) do
    N8nHubConfig.create!(
      account: account,
      config_type: 'rag_site',
      name: 'main_site',
      default_value: { 'type' => 'rag_site', 'url' => 'https://example.com', 'enabled' => true },
      is_active: true
    )
  end
  let!(:run) { N8nRagRun.create!(account: account, status: 'success', started_at: Time.current, finished_at: Time.current) }

  before do
    N8nTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
    N8nHubConfig.create!(
      account_id: account.id,
      config_type: 'setting',
      name: 'package_limit',
      default_value: {
        'name' => 'package_limit',
        'type' => 'setting',
        'value' => { 'ai_quota_mode' => 'cycle', 'rag_reindex_attempts' => 3 }
      }
    )
  end

  it 'includes RAG re-index cycle usage in the status payload' do
    period_start = Time.zone.parse(N8n::AiQuota.status(account.id)[:period_start])
    N8nRagReindexUsage.create!(
      account_id: account.id,
      hub_config: source,
      source_key: 'https://example.com',
      run: run,
      mode: 'cycle',
      period_start: period_start
    )

    row = described_class.status(account.id).find { |entry| entry[:key] == 'rag_reindex_attempts' }

    expect(row).to include(mode: 'cycle', used: 1, limit: 3, remaining: 2, unlimited: false)
  end
end
