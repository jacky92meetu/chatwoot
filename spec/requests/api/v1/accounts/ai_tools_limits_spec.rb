require 'rails_helper'

RSpec.describe 'Account AI usage summary', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }

  it 'returns credits and action usage without provider costs' do
    AiToolsAiActionCharge.create!(account_id: account.id, action: 'playground', credits: 3, mode: 'cycle', created_at: Time.current)

    get "/api/v1/accounts/#{account.id}/ai_usage", headers: admin.create_new_auth_token

    expect(response).to have_http_status(:success)
    expect(response.parsed_body['action_credits']).to include('playground' => 3)
    expect(response.parsed_body['action_credits_total']).to eq(3)
    expect(response.parsed_body).not_to have_key('costs')
    expect(response.parsed_body.dig('features', 'playground')).not_to have_key('cost_usd')
  end

  it 'rejects unauthenticated requests' do
    get "/api/v1/accounts/#{account.id}/ai_usage"

    expect(response).to have_http_status(:unauthorized)
  end
end
