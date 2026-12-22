require 'rails_helper'

RSpec.describe 'RAG source upload limits', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }

  before do
    AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                         default_value: { 'embeddingModel' => 'm1', 'chatModel' => 'm2', 'topK' => 4 })
  end

  it 'returns the effective limits to account administrators' do
    get "/api/v1/accounts/#{account.id}/ai_tools_rag_sources/upload_limits",
        headers: admin.create_new_auth_token

    expect(response).to have_http_status(:success)
    expect(response.parsed_body['local_upload']).to include(
      'max_file_bytes' => 10.megabytes, 'max_text_bytes' => 2.megabytes
    )
  end

  it 'rejects unauthenticated requests' do
    get "/api/v1/accounts/#{account.id}/ai_tools_rag_sources/upload_limits"

    expect(response).to have_http_status(:unauthorized)
  end
end
