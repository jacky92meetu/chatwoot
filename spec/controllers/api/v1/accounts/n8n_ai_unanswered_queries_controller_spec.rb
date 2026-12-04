require 'rails_helper'

RSpec.describe 'AI unanswered query APIs', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let!(:record) do
    N8nAiUnansweredQuery.create!(
      account: account,
      conversation_id: 12,
      inbox_id: 3,
      question: 'What is RON?',
      question_normalized: 'what is ron?',
      reason: 'no_context',
      status: 'open'
    )
  end

  it 'lists knowledge gaps for administrators' do
    get "/api/v1/accounts/#{account.id}/n8n_ai_unanswered_queries",
        headers: admin.create_new_auth_token

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['payload'].pluck('id')).to include(record.id)
    expect(response.parsed_body.dig('meta', 'open_count')).to eq(1)
  end

  it 'filters by status' do
    record.update!(status: 'resolved')

    get "/api/v1/accounts/#{account.id}/n8n_ai_unanswered_queries",
        params: { status: 'open' }, headers: admin.create_new_auth_token

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['payload']).to be_empty
  end

  it 'updates the gap status' do
    patch "/api/v1/accounts/#{account.id}/n8n_ai_unanswered_queries/#{record.id}",
          params: { n8n_ai_unanswered_query: { status: 'resolved' } },
          headers: admin.create_new_auth_token, as: :json

    expect(response).to have_http_status(:ok)
    expect(record.reload.status).to eq('resolved')
    expect(record.resolved_at).to be_present
    expect(record.resolved_by_id).to eq(admin.id)
  end

  it 'rejects agents' do
    get "/api/v1/accounts/#{account.id}/n8n_ai_unanswered_queries",
        headers: agent.create_new_auth_token

    expect(response).to have_http_status(:unauthorized)
  end

  it 'does not expose another account record' do
    other_account = create(:account)
    other_record = N8nAiUnansweredQuery.create!(
      account: other_account,
      question: 'Private question',
      question_normalized: 'private question',
      reason: 'no_docs'
    )

    patch "/api/v1/accounts/#{account.id}/n8n_ai_unanswered_queries/#{other_record.id}",
          params: { n8n_ai_unanswered_query: { status: 'resolved' } },
          headers: admin.create_new_auth_token, as: :json

    expect(response).to have_http_status(:not_found)
  end
end
