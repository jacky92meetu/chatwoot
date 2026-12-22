require 'rails_helper'

RSpec.describe 'AI-only mode API', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:url) { "/api/v1/accounts/#{account.id}/ai_handoff" }

  before { AiToolsHubConfig.where(account_id: account.id, name: 'handoffEnabled').delete_all }

  it 'reads and updates the setting for administrators' do
    get url, headers: admin.create_new_auth_token
    expect(response.parsed_body).to eq('ai_only_mode' => false)

    patch url, params: { ai_only_mode: true }, headers: admin.create_new_auth_token, as: :json
    expect(response.parsed_body).to eq('ai_only_mode' => true)
    expect(Ai::HandoffSettings.ai_only?(account.id)).to be(true)
  end

  it 'rejects agents' do
    get url, headers: agent.create_new_auth_token
    expect(response).to have_http_status(:unauthorized)
  end
end
