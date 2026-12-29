require 'rails_helper'

RSpec.describe 'AI availability API guard', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:headers) { admin.create_new_auth_token }

  before do
    Ai::Availability.update!(account.id, enabled: false)
  end

  it 'rejects AI playground requests while AI is disabled' do
    post "/api/v1/accounts/#{account.id}/ai_tools_ai_playground",
         params: { message: 'hello' }, headers: headers, as: :json

    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body['error']).to eq(Ai::Availability::DISABLED_MESSAGE)
  end

  it 'rejects RAG re-index requests while AI is disabled' do
    post "/api/v1/accounts/#{account.id}/ai_tools_rag_runs", params: {}, headers: headers, as: :json

    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body['error']).to eq(Ai::Availability::DISABLED_MESSAGE)
  end
end
