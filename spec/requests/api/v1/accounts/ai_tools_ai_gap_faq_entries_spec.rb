require 'rails_helper'

RSpec.describe 'Knowledge gap FAQ entries', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:url) { "/api/v1/accounts/#{account.id}/ai_tools_ai_gap_faq_entries" }

  it 'lists, creates, updates and deletes entries' do
    post url, params: { question: 'What is RON?', answer: 'RON is our loyalty currency.' }, headers: admin.create_new_auth_token

    expect(response).to have_http_status(:created)
    entry = response.parsed_body
    expect(entry).to include('question' => 'What is RON?', 'answer' => 'RON is our loyalty currency.', 'origin' => 'manual')

    get url, headers: admin.create_new_auth_token
    expect(response).to have_http_status(:success)
    expect(response.parsed_body).to contain_exactly(include('id' => entry['id']))

    patch "#{url}/#{entry['id']}", params: { question: 'What is RON?', answer: 'Updated' }, headers: admin.create_new_auth_token
    expect(response).to have_http_status(:success)
    expect(response.parsed_body['answer']).to eq('Updated')

    delete "#{url}/#{entry['id']}", headers: admin.create_new_auth_token
    expect(response).to have_http_status(:no_content)
    expect(AiToolsAiGapFaqEntry.exists?(entry['id'])).to be(false)
  end

  it 'returns validation errors' do
    post url, params: { question: '', answer: 'A' }, headers: admin.create_new_auth_token

    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body['error']).to match(/question is empty/)
  end

  it 'rejects unauthenticated requests' do
    get url

    expect(response).to have_http_status(:unauthorized)
  end
end
