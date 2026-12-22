require 'rails_helper'

RSpec.describe 'AI quota APIs', type: :request do
  let!(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:super_admin) do
    create(:super_admin).tap { |user| create(:account_user, account: account, user: user, role: :administrator) }
  end
  let(:super_admin_headers) { super_admin.create_new_auth_token }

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
      default_value: { 'name' => 'package_limit', 'type' => 'setting',
                       'value' => { 'ai_quota_mode' => 'credit', 'credit_expiry_days' => 30 } }
    )
  end

  it 'allows agents to read the quota' do
    get "/api/v1/accounts/#{account.id}/ai_quota", headers: agent.create_new_auth_token

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('enabled' => true, 'mode' => 'credit', 'remaining' => 0)
  end

  it 'includes the assigned package name' do
    package = AiToolsAiPackage.create!(name: 'Pro Pack', slug: 'pro-pack-test', settings: {})
    Ai::HubSettingStore.write_value!(account.id, AiTools::Limits::SETTING_NAME, { 'package_id' => package.id })

    get "/api/v1/accounts/#{account.id}/ai_quota", headers: agent.create_new_auth_token

    expect(response.parsed_body['package_name']).to eq('Pro Pack')
  end

  it 'allows a super admin to top up credits' do
    post "/api/v1/accounts/#{account.id}/ai_credits",
         params: { ai_credit: { amount: 5, expires_in_days: 30 } },
         headers: super_admin_headers, as: :json

    expect(response).to have_http_status(:created)
    expect(response.parsed_body['balance']).to eq(5)
    expect(response.parsed_body.dig('ai_quota', 'remaining')).to eq(5)
  end

  it 'allows a super admin to set an exact credit balance' do
    post "/api/v1/accounts/#{account.id}/ai_credits_set",
         params: { ai_credit_set: { target_balance: 12, note: 'Manual set' } },
         headers: super_admin_headers, as: :json

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['balance']).to eq(12)
    expect(response.parsed_body.dig('ai_quota', 'remaining')).to eq(12)
    expect(AiToolsAiCreditTransaction.last).to have_attributes(reason: 'manual_set', target_balance: 12)
  end

  it 'rejects top-ups from non-super-admins' do
    post "/api/v1/accounts/#{account.id}/ai_credits",
         params: { ai_credit: { amount: 5 } },
         headers: agent.create_new_auth_token, as: :json

    expect(response).to have_http_status(:unauthorized)
    expect(AiToolsAiCreditAccount.find_by(account_id: account.id)).to be_nil
  end
end
