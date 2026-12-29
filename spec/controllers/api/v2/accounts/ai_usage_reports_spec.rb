require 'rails_helper'

RSpec.describe 'AI usage report API', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:admin_headers) { admin.create_new_auth_token }

  before do
    AiToolsTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
  end

  it 'returns the AI usage report for administrators' do
    get "/api/v2/accounts/#{account.id}/reports/ai_usage",
        params: { since: 30.days.ago.to_i, until: Time.current.to_i, group_by: 'day', timezone_offset: 0 },
        headers: admin_headers

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('mode', 'summary', 'series', 'periods', 'transactions')
  end

  it 'rejects agents' do
    get "/api/v2/accounts/#{account.id}/reports/ai_usage",
        params: { since: 30.days.ago.to_i, until: Time.current.to_i },
        headers: agent.create_new_auth_token

    expect(response).to have_http_status(:unauthorized)
  end

  it 'rejects agents with report_manage permission' do
    custom_role = create(:custom_role, account: account, permissions: ['report_manage'])
    report_manager = create(:user, account: account, role: :agent)
    account.account_users.find_by!(user_id: report_manager.id).update!(custom_role: custom_role)

    get "/api/v2/accounts/#{account.id}/reports/ai_usage",
        params: { since: 30.days.ago.to_i, until: Time.current.to_i },
        headers: report_manager.create_new_auth_token

    expect(response).to have_http_status(:unauthorized)
  end
end
