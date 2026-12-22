require 'rails_helper'

RSpec.describe 'AI assistant settings', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }

  it 'reads and writes the show name and global prompt' do
    patch "/api/v1/accounts/#{account.id}/ai_tools_ai_assistant",
          params: { show_name: 'Melorita', global_system_prompt: 'Use short answers.',
                    rag_answer_rules: 'Use only the knowledge base.' },
          headers: admin.create_new_auth_token

    expect(response).to have_http_status(:success)
    expect(response.parsed_body).to include('show_name' => 'Melorita',
                                           'global_system_prompt' => 'Use short answers.',
                                           'rag_answer_rules' => 'Use only the knowledge base.')

    get "/api/v1/accounts/#{account.id}/ai_tools_ai_assistant", headers: admin.create_new_auth_token
    expect(response).to have_http_status(:success)
    expect(response.parsed_body['show_name']).to eq('Melorita')
    expect(response.parsed_body['rag_answer_rules']).to eq('Use only the knowledge base.')
  end

  it 'rejects unauthenticated requests' do
    get "/api/v1/accounts/#{account.id}/ai_tools_ai_assistant"
    expect(response).to have_http_status(:unauthorized)
  end
end
