require 'rails_helper'

RSpec.describe 'AI answer cache API', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:url) { "/api/v1/accounts/#{account.id}/ai_cache" }

  it 'reads, updates and clears the cache for administrators' do
    get url, headers: admin.create_new_auth_token
    expect(response).to have_http_status(:ok)

    patch url, params: { cache_enabled: true, cache_expiry_hours: 24 }, headers: admin.create_new_auth_token, as: :json
    expect(response.parsed_body['cache_expiry_hours']).to eq(24)

    delete url, headers: admin.create_new_auth_token
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to include('cleared')
  end

  it 'rejects agents' do
    get url, headers: agent.create_new_auth_token
    expect(response).to have_http_status(:unauthorized)
  end
end
