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

  it 'returns the gap fix credits charged this month and in total' do
    record.update!(fix_credits_charged: 2, analysed_at: Time.current)
    create_other = record.dup.tap { |r| r.assign_attributes(fix_credits_charged: 3, analysed_at: 2.months.ago) }
    create_other.save!

    get "/api/v1/accounts/#{account.id}/n8n_ai_unanswered_queries", headers: admin.create_new_auth_token

    expect(response.parsed_body['meta']).to include('fix_credits_month' => 2, 'fix_credits_total' => 5)
  end

  it 'reports the daily AI analysis limit in the index meta' do
    Ai::GapSettings.update!(account.id, 'maxAnalysesPerDay' => 1)
    record.update!(fix_queued_at: 1.hour.ago)

    get "/api/v1/accounts/#{account.id}/n8n_ai_unanswered_queries", headers: admin.create_new_auth_token

    expect(response.parsed_body.dig('meta', 'daily_analysis')).to include('limit' => 1, 'used' => 1, 'reached' => true)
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

    it 'reads and updates the analysis settings, but ignores the superadmin-only charge' do
      Ai::GapSettings.update!(account.id, 'approveChargeCredits' => 4)
      get "#{base_url}/settings", headers: admin.create_new_auth_token
      expect(response.parsed_body['settings']).to include('autoFix' => false, 'approveChargeCredits' => 4)

      patch "#{base_url}/settings", params: { settings: { autoFix: true, approveChargeCredits: 2, model: 'x/y' } },
                                    headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['settings']).to include('autoFix' => true, 'approveChargeCredits' => 4, 'model' => '')
    end

    it 'saves a manual fix for free and never exposes the AI cost' do
      record.update!(reason: 'model_no_answer', analysis_cost_usd: 0.01, ai_analysis: { 'cost_usd' => 0.01, 'summary' => 's' })

      post "#{base_url}/#{record.id}/manual_fix", params: { question: 'Q?', answer: 'A' }, headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('fix_status' => 'approved', 'fix_credits_charged' => 0)
      expect(response.parsed_body).not_to have_key('analysis_cost_usd')
      expect(response.parsed_body['ai_analysis']).not_to have_key('cost_usd')
    end

    it 'saves a pasted URL as a source through the manual fix' do
      record.update!(reason: 'no_context')

      expect do
        post "#{base_url}/#{record.id}/manual_fix", params: { url: 'https://example.com/page' },
                                                    headers: admin.create_new_auth_token, as: :json
      end.to have_enqueued_job(Ai::GapUrlIndexJob)

      expect(response).to have_http_status(:ok)
      expect(N8nRagSource.where(account_id: account.id).first.value['source_type']).to eq('url')
    end

    it 'blocks analysis when the superadmin disabled gap fixing' do
      record.update!(reason: 'model_no_answer')
      Ai::GapFeature.update!(account.id, fix_enabled: false)

      post "#{base_url}/#{record.id}/analyze", headers: admin.create_new_auth_token

      expect(response).to have_http_status(:forbidden)
      expect(record.reload.fix_status).to be_nil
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

    it 'cannot reject an auto-fixed suggestion' do
      record.update!(fix_status: 'ready', fix_auto: true)

      post "#{base_url}/#{record.id}/reject", headers: admin.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
      expect(record.reload.fix_status).to eq('ready')
    end

    it 'enforces the per-question analysis cap, except a retry after a failure' do
      Ai::GapSettings.update!(account.id, 'maxAnalysesPerQuestion' => 1)
      record.update!(reason: 'model_no_answer', fix_status: 'rejected', fix_analysis_count: 1)
      post "#{base_url}/#{record.id}/analyze", headers: admin.create_new_auth_token
      expect(response).to have_http_status(:unprocessable_entity)

      record.update!(fix_status: 'failed')
      post "#{base_url}/#{record.id}/analyze", headers: admin.create_new_auth_token
      expect(response).to have_http_status(:ok)
    end
  end
end
