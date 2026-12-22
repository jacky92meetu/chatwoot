require 'rails_helper'

RSpec.describe AiTools::Limits do
  let(:account) { create(:account) }
  let!(:source) do
    AiToolsRagSource.create!(
      account: account,
      name: 'main_site',
      default_value: { 'type' => 'rag_site', 'url' => 'https://example.com', 'enabled' => true },
      is_active: true
    )
  end
  let!(:run) { AiToolsRagRun.create!(account: account, status: 'success', started_at: Time.current, finished_at: Time.current) }

  before do
    AiToolsTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
    AiToolsHubConfig.create!(
      account_id: account.id,
      config_type: 'setting',
      name: 'package_limit',
      default_value: {
        'name' => 'package_limit',
        'type' => 'setting',
        'value' => { 'ai_quota_mode' => 'cycle', 'rag_pages' => 3 }
      }
    )
  end

  it 'does not expose a separate RAG attempt limit' do
    AiToolsRagReindexUsage.create!(
      account_id: account.id,
      hub_config: source,
      source_key: 'https://example.com',
      run: run,
      mode: 'cycle',
      period_start: Time.zone.parse(AiTools::AiQuota.status(account.id)[:period_start])
    )

    keys = described_class.status(account.id).map { |entry| entry[:key] }

    expect(keys).not_to include('rag_reindex_attempts')
    expect(keys).to include('ai_replies_month')
  end

  it 'defaults the keyword rule limit to 100 and respects an explicit unlimited value' do
    expect(described_class.limit_for(account.id, 'keyword_rules')).to eq(100)
    expect(described_class.default_for('keyword_rules')).to eq(100)

    allow(described_class).to receive(:setting_values).and_return('keyword_rules' => 0)

    expect(described_class.limit_for(account.id, 'keyword_rules')).to be_nil
  end

  it 'stores an explicit zero keyword rule limit as unlimited' do
    Ai::PackageLimitSettings.update!(account.id, 'keyword_rules' => 0)

    expect(described_class.limit_for(account.id, 'keyword_rules')).to be_nil
  end

  it 'counts inactive keyword rules as usage and blocks creating past the limit' do
    AiToolsAiIntentRule.where(account_id: account.id).delete_all
    allow(described_class).to receive(:setting_values).and_return('keyword_rules' => 1)
    AiToolsAiIntentRule.create!(account: account, name: 'inactive_rule', keywords: ['x'], is_active: false)

    expect(described_class.usage_for(account.id, 'keyword_rules')).to eq(1)
    expect { described_class.check!(account.id, 'keyword_rules') }
      .to raise_error(described_class::LimitError, /AI keyword rules limit reached \(1\)/)
  end

  it 'counts inactive API spokes and OpenAPI imports as usage' do
    before_count = described_class.usage(account.id)['spokes']
    allow(AiTools::SpokeUrlGuard).to receive(:allowed?).and_return(true)
    AiToolsSpokeConfig.create!(account_id: account.id, name: 'on', api_template: '{}', is_active: true)
    AiToolsSpokeConfig.create!(account_id: account.id, name: 'off', api_template: '{}', is_active: false)
    AiToolsSpokeImport.create!(account_id: account.id, name: 'on', url: 'https://x.test/a.json', is_active: true)
    AiToolsSpokeImport.create!(account_id: account.id, name: 'off', url: 'https://x.test/b.json', is_active: false)

    expect(described_class.usage(account.id).slice('spokes')).to eq('spokes' => before_count + 2)
  end
end
