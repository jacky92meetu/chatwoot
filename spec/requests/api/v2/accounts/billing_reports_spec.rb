require 'rails_helper'

RSpec.describe 'Account billing reports', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:other_account) { create(:account) }

  it 'lists only the current account cycles and returns cycle details' do
    cycle = AiToolsAiUsagePeriod.create!(account_id: account.id, period_start: Time.utc(2026, 12, 1),
                                         period_end: Time.utc(2027, 2, 1), used: 3, status: 'active')
    older = AiToolsAiUsagePeriod.create!(account_id: account.id, period_start: Time.utc(2026, 10, 1),
                                         period_end: Time.utc(2026, 12, 1), used: 1, status: 'closed')
    other = AiToolsAiUsagePeriod.create!(account_id: other_account.id, period_start: Time.utc(2026, 12, 1),
                                         period_end: Time.utc(2027, 1, 1), used: 1, status: 'closed')
    AiToolsAiActionCharge.create!(account_id: account.id, action: 'playground', credits: 2, mode: 'cycle',
                                  cycle_id: cycle.id, created_at: Time.utc(2026, 12, 5))

    get "/api/v2/accounts/#{account.id}/reports/billing_cycles", headers: admin.create_new_auth_token
    expect(response).to have_http_status(:success)
    cycles = response.parsed_body['cycles']
    expect(cycles.map { |row| row['id'] }).to eq([cycle.id, older.id])
    expect(cycles.first).to include('credits_used' => 3, 'period_start_date' => '2026-12-01',
                                    'period_end_date' => '2027-01-31', 'status' => 'active')

    get "/api/v2/accounts/#{account.id}/reports/billing_cycles/#{cycle.id}", headers: admin.create_new_auth_token
    expect(response).to have_http_status(:success)
    expect(response.parsed_body.dig('cycle', 'detail', 'action_credits')).to include('playground' => 2)

    get "/api/v2/accounts/#{account.id}/reports/billing_cycles/#{other.id}", headers: admin.create_new_auth_token
    expect(response).to have_http_status(:not_found)
  end

  it 'rejects unauthenticated requests' do
    get "/api/v2/accounts/#{account.id}/reports/billing_cycles"
    expect(response).to have_http_status(:unauthorized)
  end

  it 'rejects agents and custom report managers' do
    agent = create(:user, account: account, role: :agent)
    get "/api/v2/accounts/#{account.id}/reports/billing_cycles", headers: agent.create_new_auth_token
    expect(response).to have_http_status(:unauthorized)

    custom_role = create(:custom_role, account: account, permissions: ['report_manage'])
    report_manager = create(:user, account: account, role: :agent)
    account.account_users.find_by!(user_id: report_manager.id).update!(custom_role: custom_role)
    get "/api/v2/accounts/#{account.id}/reports/billing_cycles", headers: report_manager.create_new_auth_token
    expect(response).to have_http_status(:unauthorized)
  end
end
