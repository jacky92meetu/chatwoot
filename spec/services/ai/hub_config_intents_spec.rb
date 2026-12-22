require 'rails_helper'

RSpec.describe Ai::HubConfig, 'intent rules' do
  let(:account) { create(:account) }

  before do
    AiToolsTenantRoute.create!(account_id: account.id, chatwoot_api_workflow_id: SecureRandom.uuid, bot_api_token: 'b',
                           agent_api_token: 'a', chatwoot_base_url: 'http://chatwoot:3000', is_active: true)
    AiToolsHubConfig.where(account_id: account.id, config_type: 'intent').delete_all
    AiToolsAiIntentRule.where(account_id: account.id).delete_all
  end

  it 'merges active database rules with the direct hub intents' do
    AiToolsHubConfig.create!(account_id: account.id, config_type: 'intent', name: 'greeting',
                         default_value: { 'name' => 'greeting', 'type' => 'intent', 'direct' => true, 'keywords' => ['hi'] })
    AiToolsAiIntentRule.create!(account: account, name: 'pricing', description: 'Prices', keywords: ['price'])
    AiToolsAiIntentRule.create!(account: account, name: 'disabled', keywords: ['x'], is_active: false)

    intents = described_class.load(account.id)[:intents]

    expect(intents.pluck('name')).to eq(%w[greeting pricing])
    expect(intents.last).to include('keywords' => ['price'], 'description' => 'Prices')
  end
end

RSpec.describe Ai::PiiSettings do
  it 'is disabled when no setting row exists' do
    expect(described_class.enabled?(create(:account).id)).to be(false)
  end
end
