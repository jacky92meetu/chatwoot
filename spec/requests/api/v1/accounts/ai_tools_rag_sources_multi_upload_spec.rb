require 'rails_helper'

RSpec.describe 'RAG multiple local file upload', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:headers) { admin.create_new_auth_token }
  let(:url) { "/api/v1/accounts/#{account.id}/ai_tools_rag_sources" }

  before do
    AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                         default_value: { 'embeddingModel' => 'm1', 'chatModel' => 'm2', 'topK' => 6 })
    allow(Ai::RagUploadSettings).to receive(:settings_for).and_return('max_file_bytes' => 10, 'max_text_bytes' => 100)
    allow(Ai::RagFileProcessJob).to receive(:perform_later)
  end

  def data_url(bytes)
    "data:text/plain;base64,#{Base64.strict_encode64(bytes)}"
  end

  def payload(files)
    {
      ai_tools_rag_source: {
        source_type: 'file',
        files: files.map { |name, bytes| { filename: name, content_type: 'text/plain', file_data: data_url(bytes) } }
      }
    }
  end

  it 'creates one source and upload per file when every file is under the per-file limit' do
    expect do
      post url, params: payload([['one.txt', '123456'], ['two.txt', 'abcdef']]), headers: headers, as: :json
    end.to change(AiToolsRagSource, :count).by(2).and change(AiToolsRagUpload, :count).by(2)

    expect(response).to have_http_status(:accepted)
    expect(response.parsed_body['sources'].map { |source| source['name'] }).to contain_exactly('one', 'two')
    expect(response.parsed_body['uploads'].length).to eq(2)
  end

  it 'numbers sources whose file names repeat' do
    post url, params: payload([['one.txt', '123456']]), headers: headers, as: :json
    post url, params: payload([['one.txt', '123456'], ['one.md', 'abcdef']]), headers: headers, as: :json

    expect(response).to have_http_status(:accepted)
    expect(AiToolsRagSource.where(account_id: account.id).pluck(:name)).to contain_exactly('one', 'one (2)', 'one (3)')
  end

  it 'rejects the whole batch when one file exceeds the per-file limit' do
    expect do
      post url, params: payload([['ok.txt', '123456'], ['big.txt', '12345678901']]), headers: headers, as: :json
    end.to change(AiToolsRagSource, :count).by(0).and change(AiToolsRagUpload, :count).by(0)

    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body['error']).to include('too large')
  end
end
