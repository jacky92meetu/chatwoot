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

  it 'filters by origin and exposes it' do
    playground = N8nAiUnansweredQuery.create!(account: account, question: 'Test Q', question_normalized: 'test q',
                                              reason: 'no_docs', origin: 'playground')

    get "/api/v1/accounts/#{account.id}/n8n_ai_unanswered_queries",
        params: { origin: 'playground' }, headers: admin.create_new_auth_token

    expect(response.parsed_body['payload'].pluck('id')).to eq([playground.id])
    expect(response.parsed_body['payload'].first['origin']).to eq('playground')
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

  describe 'AI fix suggestions' do
    let(:base_url) { "/api/v1/accounts/#{account.id}/n8n_ai_unanswered_queries" }

    it 'reads and updates the analysis settings, defaulting to no charge' do
      get "#{base_url}/settings", headers: admin.create_new_auth_token
      expect(response.parsed_body['settings']).to include('autoFix' => false, 'approveChargeCredits' => 0)

      patch "#{base_url}/settings", params: { settings: { autoFix: true, approveChargeCredits: 2 } },
                                    headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['settings']).to include('autoFix' => true, 'approveChargeCredits' => 2)
    end

    it 'queues an analysis for an analyzable gap' do
      record.update!(reason: 'model_no_answer')

      expect { post "#{base_url}/#{record.id}/analyze", headers: admin.create_new_auth_token }
        .to have_enqueued_job(Ai::GapAnalysisJob).with(record.id, false)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['fix_status']).to eq('queued')
    end

    it 'refuses to analyze gaps that content cannot fix' do
      record.update!(reason: 'llm_error')

      post "#{base_url}/#{record.id}/analyze", headers: admin.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'approves a ready suggestion and rejects another' do
      record.update!(fix_status: 'ready', ai_analysis: { 'faq_question' => 'What is RON?', 'faq_answer' => 'Loyalty currency.' })

      post "#{base_url}/#{record.id}/approve", params: { answer: 'Our loyalty currency.' },
                                               headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['fix_status']).to eq('approved')

      other = N8nAiUnansweredQuery.create!(account: account, question: 'Q2', question_normalized: 'q2', reason: 'no_context',
                                           fix_status: 'ready')
      post "#{base_url}/#{other.id}/reject", headers: admin.create_new_auth_token
      expect(other.reload.fix_status).to eq('rejected')
    end

    it 'queues one analysis per distinct open question with analyze_all' do
      record.update!(reason: 'model_no_answer')
      N8nAiUnansweredQuery.create!(account: account, question: 'what is ron?', question_normalized: 'what is ron?',
                                   reason: 'no_context')

      post "#{base_url}/analyze_all", headers: admin.create_new_auth_token

      expect(response.parsed_body['queued']).to eq(1)
    end
  end
end
