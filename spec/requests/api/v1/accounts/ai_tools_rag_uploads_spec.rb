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

  it 'rejects an upload once the daily re-index limit is used up' do
    allow(Ai::ReindexCooldown).to receive(:daily_status).and_return(reached: true, used: 2, limit: 2)
    encoded = Base64.strict_encode64('one too many')

    post "/api/v1/accounts/#{account.id}/ai_tools_rag_sources",
         params: { ai_tools_rag_source: { source_type: 'file', name: 'Blocked', filename: 'b.txt',
                                          content_type: 'text/plain', file_data: "data:text/plain;base64,#{encoded}" } },
         headers: admin.create_new_auth_token

    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.body).to include('Daily re-index limit reached')
    expect(AiToolsRagSource.where(account_id: account.id)).to be_empty
  end

  it 'keeps counting an upload after its source is deleted, without listing it' do
    source = AiToolsRagSource.create!(account: account, name: 'doc', default_value: { 'source_type' => 'file' })
    upload = AiToolsRagUpload.create!(account: account, source: source, filename: 'a.txt', raw_content: 'secret')

    source.destroy!

    expect(upload.reload).to have_attributes(source_id: nil, raw_content: nil)
    expect(AiToolsRagUpload.where(account_id: account.id).where('created_at >= ?', 1.day.ago).count).to eq(1)

    get "/api/v1/accounts/#{account.id}/ai_tools_rag_uploads", headers: admin.create_new_auth_token
    expect(response.parsed_body['uploads']).to be_empty
  end

  it 'rejects unauthenticated progress requests' do
    get "/api/v1/accounts/#{account.id}/ai_tools_rag_uploads"
    expect(response).to have_http_status(:unauthorized)
  end
end
