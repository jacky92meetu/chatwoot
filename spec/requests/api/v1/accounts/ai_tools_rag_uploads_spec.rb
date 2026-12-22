require 'rails_helper'

RSpec.describe 'RAG local uploads', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }

  before do
    AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                         default_value: { 'embeddingModel' => 'm1', 'chatModel' => 'm2', 'topK' => 4 })
  end

  it 'queues a local file upload and exposes its progress' do
    encoded = Base64.strict_encode64('hello from a local upload')
    post "/api/v1/accounts/#{account.id}/ai_tools_rag_sources",
         params: { ai_tools_rag_source: { source_type: 'file', name: 'Uploaded guide',
                                      filename: 'guide.txt', content_type: 'text/plain',
                                      file_data: "data:text/plain;base64,#{encoded}" } },
         headers: admin.create_new_auth_token

    expect(response).to have_http_status(:accepted)
    upload = AiToolsRagUpload.find_by!(account_id: account.id)
    expect(upload.status).to eq('queued')
    expect(upload.source.name).to eq('Uploaded guide')

    get "/api/v1/accounts/#{account.id}/ai_tools_rag_uploads", headers: admin.create_new_auth_token
    expect(response).to have_http_status(:success)
    expect(response.parsed_body['uploads'].first).to include('filename' => 'guide.txt', 'status' => 'queued')
  end

  it 'rejects unauthenticated progress requests' do
    get "/api/v1/accounts/#{account.id}/ai_tools_rag_uploads"
    expect(response).to have_http_status(:unauthorized)
  end
end
