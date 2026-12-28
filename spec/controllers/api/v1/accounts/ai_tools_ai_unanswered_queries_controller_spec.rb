require 'rails_helper'

RSpec.describe 'AI unanswered query APIs', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let!(:record) do
    AiToolsAiUnansweredQuery.create!(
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
    get "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries",
        headers: admin.create_new_auth_token

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['payload'].pluck('id')).to include(record.id)
    expect(response.parsed_body.dig('meta', 'open_count')).to eq(1)
  end

  it 'lists the most repeated questions first when asked' do
    twice = Array.new(2) do
      AiToolsAiUnansweredQuery.create!(account: account, question: 'Repeat me', question_normalized: 'repeat me', reason: 'no_context')
    end
    newest = AiToolsAiUnansweredQuery.create!(account: account, question: 'Newest', question_normalized: 'newest', reason: 'no_context')

    get "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries", headers: admin.create_new_auth_token
    expect(response.parsed_body['payload'].first['id']).to eq(newest.id)

    get "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries", params: { sort: 'repeated' },
                                                                         headers: admin.create_new_auth_token
    expect(response.parsed_body['payload'].first(2).pluck('id')).to match_array(twice.map(&:id))
  end

  it 'includes semantically similar open questions in the response' do
    record.update!(question_embedding: [1.0, 0.0], question_embedding_signature: 'embedding-v1')
    similar = AiToolsAiUnansweredQuery.create!(
      account: account, question: 'How do I pay?', question_normalized: 'how do i pay?',
      reason: 'no_context', question_embedding: [0.99, 0.01], question_embedding_signature: 'embedding-v1'
    )

    get "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries",
        params: { q: 'What is RON?' }, headers: admin.create_new_auth_token

    result = response.parsed_body['payload'].first['similar_gaps']

    expect(result.pluck('id')).to eq([similar.id])
    expect(result.first).to include('question' => similar.question)
    expect(result.first['similarity']).to be_within(0.001).of(1.0)
  end

  it 'exposes the linked conversation display id and source message id' do
    conversation = create(:conversation, account: account)
    record.update!(conversation_id: conversation.display_id, source_message_id: 99)
    playground = record.dup.tap do |row|
      row.assign_attributes(origin: 'playground', conversation_id: nil, source_message_id: nil,
                            question: 'Playground gap', question_normalized: 'playground gap')
    end
    playground.save!

    get "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries",
        headers: admin.create_new_auth_token

    rows = response.parsed_body['payload'].index_by { |r| r['id'] }
    expect(rows[record.id]).to include('conversation_display_id' => conversation.display_id, 'source_message_id' => 99)
    expect(rows[playground.id]['conversation_display_id']).to be_nil
  end

  describe 'bulk actions' do
    let!(:second) do
      row = record.dup
      row.assign_attributes(question: 'Second gap', question_normalized: 'second gap')
      row.save!
      row
    end

    it 'resolves selected gaps' do
      post "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/bulk",
           params: { bulk_action: 'resolve', ids: [record.id] }, headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      expect(record.reload.status).to eq('resolved')
      expect(second.reload.status).to eq('open')
    end

    it 'deletes all matching filtered gaps' do
      post "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/bulk",
           params: { bulk_action: 'delete', select_all: true, status: 'open' },
           headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      expect(AiToolsAiUnansweredQuery.where(account_id: account.id)).to be_empty
    end
  end
  it 'pages knowledge gaps with a 20 default and a changeable per_page' do
    24.times { |i| record.dup.tap { |r| r.assign_attributes(question: "Q#{i}", question_normalized: "q#{i}") }.save! }
    url = "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries"

    get url, headers: admin.create_new_auth_token
    expect(response.parsed_body['payload'].size).to eq(20)
    expect(response.parsed_body['meta']).to include('count' => 25, 'per_page' => 20)

    get url, params: { per_page: 10, page: 3 }, headers: admin.create_new_auth_token
    expect(response.parsed_body['payload'].size).to eq(5)
    expect(response.parsed_body['meta']).to include('per_page' => 10, 'page' => 3)
  end

  it 'returns the gap fix credits charged this month and in total' do
    record.update!(fix_credits_charged: 2, analysed_at: Time.current)
    create_other = record.dup.tap { |r| r.assign_attributes(fix_credits_charged: 3, analysed_at: 2.months.ago) }
    create_other.save!

    get "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries", headers: admin.create_new_auth_token

    expect(response.parsed_body['meta']).to include('fix_credits_month' => 2, 'fix_credits_total' => 5)
  end

  it 'reports the daily AI analysis limit in the index meta' do
    Ai::GapSettings.update!(account.id, 'maxAnalysesPerDay' => 1)
    AiToolsAiGapAnalysisRun.create!(account_id: account.id, query_id: record.id, created_at: 1.hour.ago)

    get "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries", headers: admin.create_new_auth_token

    expect(response.parsed_body.dig('meta', 'daily_analysis')).to include('limit' => 1, 'used' => 1, 'reached' => true)
  end

  it 'counts every analysis of the same gap, with or without a data URL' do
    Ai::GapSettings.update!(account.id, 'maxAnalysesPerDay' => 5)
    allow(Ai::GapAnalysisJob).to receive(:perform_later)

    record.queue_analysis!
    record.update!(fix_status: 'ready')
    record.queue_analysis!(data_url: 'https://example.com/api.json')

    expect(AiToolsAiUnansweredQuery.daily_analysis_limit(account.id)).to include(limit: 5, used: 2, reached: false)
  end

  describe 'GET duplicates' do
    let(:path) { "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/#{record.id}/duplicates" }

    before { allow(Ai::GapFeature).to receive(:fix_enabled?).and_return(true) }

    it 'reports keyword rules, same-name spokes and same-URL sources that already exist' do
      AiToolsAiIntentRule.create!(account_id: account.id, name: 'ron_rule', keywords: ['ron'], reply: 'x')
      config = { 'source_type' => 'url', 'url' => 'https://example.com/page' }
      AiToolsRagSource.create!(account_id: account.id, name: 'Page', default_value: config, value: config)

      get path, params: { kind: 'faq', url: 'https://example.com/page/' }, headers: admin.create_new_auth_token

      found = response.parsed_body['duplicates']
      expect(found.pluck('kind')).to contain_exactly('rag', 'keyword')
    end

    it 'returns nothing when nothing overlaps' do
      get path, params: { kind: 'spoke', name: 'brand_new' }, headers: admin.create_new_auth_token

      expect(response.parsed_body['duplicates']).to be_empty
    end

    it 'matches any of the selected keywords' do
      AiToolsAiIntentRule.create!(account_id: account.id, name: 'hours_rule', keywords: ['opening hours'])
      AiToolsAiIntentRule.create!(account_id: account.id, name: 'closing_rule', keywords: ['closing time'])

      get path, params: { kind: 'keyword', keywords: "opening hours\nclosing time" }, headers: admin.create_new_auth_token

      expect(response.parsed_body['duplicates'].pluck('detail')).to contain_exactly(
        'Keyword "opening hours" already matches.',
        'Keyword "closing time" already matches.'
      )
    end
  end

  describe 'POST add_intent_keyword' do
    let(:path) { "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/#{record.id}/add_intent_keyword" }

    before { allow(Ai::GapFeature).to receive(:fix_enabled?).and_return(true) }

    it 'creates a rule with a fixed reply and approves the gap' do
      post path, params: { keyword: 'Opening Hours', reply: 'We open 9-5.' }, headers: admin.create_new_auth_token

      expect(response).to have_http_status(:ok)
      rule = AiToolsAiIntentRule.where(account_id: account.id).find { |r| r.keywords == ['opening hours'] }
      expect(rule).to have_attributes(keywords: ['opening hours'], reply: 'We open 9-5.')
      expect(record.reload.fix_status).to eq('approved')
    end

    it 'creates a rule with multiple keywords and a description' do
      post path, params: {
        keywords: ['Opening Hours', 'open hours'],
        description: 'Questions about opening hours',
        reply: 'We open 9-5.'
      }, headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      rule = AiToolsAiIntentRule.where(account_id: account.id).find { |r| r.keywords.include?('opening hours') }
      expect(rule).to have_attributes(
        keywords: ['opening hours', 'open hours'],
        description: 'Questions about opening hours',
        reply: 'We open 9-5.'
      )
      expect(record.reload.ai_analysis).to include(
        'approved_keywords' => ['opening hours', 'open hours'],
        'approved_keyword' => 'opening hours',
        'approved_rule' => rule.name
      )
    end

    it 'blocks creating a new rule when the keyword rule limit is reached but still allows appending' do
      Ai::PackageLimitSettings.update!(account.id, 'keyword_rules' => 1)
      rule = AiToolsAiIntentRule.create!(account: account, name: 'existing_rule', keywords: ['existing'])

      post path, params: { keyword: 'another' }, headers: admin.create_new_auth_token
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to match(/AI keyword rules limit reached \(1\)/)

      post path, params: { keywords: %w[added], rule_id: rule.id }, headers: admin.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)
      expect(rule.reload.keywords).to include('added')
    end

    it 'appends multiple keywords to an existing rule' do
      rule = AiToolsAiIntentRule.create!(account: account, name: 'hours', keywords: ['open'])

      post path, params: { keywords: %w[closing starts], rule_id: rule.id },
                 headers: admin.create_new_auth_token, as: :json

      expect(rule.reload.keywords).to eq(%w[open closing starts])
    end

    it 'allows a new rule without a fixed reply and uses the provided name' do
      post path, params: { keyword: 'baby sugar glider', name: 'sugar_glider_baby' },
                 headers: admin.create_new_auth_token

      expect(response).to have_http_status(:ok)
      rule = AiToolsAiIntentRule.find_by!(account_id: account.id, name: 'sugar_glider_baby')
      expect(rule).to have_attributes(keywords: ['baby sugar glider'], reply: nil)
    end
  end

  describe 'POST test_draft' do
    let(:path) { "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/#{record.id}/test_draft" }
    let(:playground) { instance_double(Ai::HubPlayground, call: { reply: 'Draft reply', handoff: false, source: 'ai_tools-rag', route: 'rag', intent: 'simple_chat' }) }

    before do
      allow(Ai::GapFeature).to receive(:fix_enabled?).and_return(true)
      allow(Ai::HubPlayground).to receive(:new).and_return(playground)
    end

    it 'injects the draft as context, counts the test and enforces maxFaqTests' do
      allow(Ai::GapSettings).to receive(:for).and_return(Ai::GapSettings::DEFAULTS.merge('maxFaqTests' => 1))
      params = { question: 'Q?', answer: 'A.', url: 'https://x.test' }

      post path, params: params, headers: admin.create_new_auth_token

      expect(Ai::HubPlayground).to have_received(:new).with(hash_including(extra_context: "Q: Q?\nA: A.\nSource: https://x.test"))
      expect(response.parsed_body).to include('reply' => 'Draft reply', 'usable' => true, 'tests' => { 'used' => 1, 'limit' => 1 })

      post path, params: params, headers: admin.create_new_auth_token
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'accumulates the test count across gap rows with the same question' do
      allow(Ai::GapSettings).to receive(:for).and_return(Ai::GapSettings::DEFAULTS.merge('maxFaqTests' => 2))
      record.update!(ai_analysis: { 'draft_tests' => 1 })
      twin = AiToolsAiUnansweredQuery.create!(account: account, conversation_id: 13, inbox_id: 3, question: record.question,
                                          question_normalized: record.question_normalized, reason: 'no_context', status: 'open')
      params = { question: 'Q?', answer: 'A.' }

      post "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/#{twin.id}/test_draft", params: params, headers: admin.create_new_auth_token
      expect(response.parsed_body['tests']).to eq('used' => 2, 'limit' => 2)

      post "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/#{twin.id}/test_draft", params: params, headers: admin.create_new_auth_token
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'requires a question and an answer or a URL' do
      post path, params: { question: 'Q?' }, headers: admin.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'uses the page text when only a URL is given' do
      allow(Ai::GapPageText).to receive(:fetch).with('https://x.test').and_return('Page says hello')

      post path, params: { question: 'Q?', url: 'https://x.test' }, headers: admin.create_new_auth_token

      expect(Ai::HubPlayground).to have_received(:new).with(hash_including(extra_context: "Q: Q?\nA: Page says hello\nSource: https://x.test"))
    end

    it 'does not consume a test when the page cannot be read' do
      allow(Ai::GapPageText).to receive(:fetch).and_raise(Ai::GapPageText::Error, 'Could not read the page')

      post path, params: { question: 'Q?', url: 'https://x.test' }, headers: admin.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
      expect(record.reload.ai_analysis.to_h['draft_tests'].to_i).to eq(0)
    end

    it 'reports that the draft was not used when another route answered' do
      other = instance_double(Ai::HubPlayground, call: { reply: 'Hello!', handoff: false, source: 'direct', route: 'direct', intent: 'greeting' })
      allow(Ai::HubPlayground).to receive(:new).and_return(other)

      post path, params: { question: 'Q?', answer: 'A.' }, headers: admin.create_new_auth_token

      expect(response.parsed_body).to include('uses_draft' => false, 'usable' => false, 'intent' => 'greeting')
    end

    it 'passes the superadmin skip-intent setting to the playground' do
      allow(Ai::GapSettings).to receive(:for).and_return(Ai::GapSettings::DEFAULTS.merge('draftTestSkipIntent' => true))

      post path, params: { question: 'Q?', answer: 'A.' }, headers: admin.create_new_auth_token

      expect(Ai::HubPlayground).to have_received(:new).with(hash_including(skip_intent: true))
    end
  end

  describe 'POST test_faq' do
    before { allow(Ai::GapFeature).to receive(:fix_enabled?).and_return(true) }

    it 'returns the real AI reply as a usable FAQ answer without logging a new gap' do
      playground = instance_double(Ai::HubPlayground, call: { reply: 'It eats grass.', source: 'rag', handoff: false,
                                                              trace: { rag_sources: ['https://x.test/a'] } })
      allow(Ai::HubPlayground).to receive(:new).with(hash_including(message: 'What does it eat?', log_gaps: false, skip_intent: true)).and_return(playground)

      expect do
        post "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/#{record.id}/test_faq",
             params: { question: 'What does it eat?' }, headers: admin.create_new_auth_token
      end.not_to change(AiToolsAiUnansweredQuery, :count)

      expect(response.parsed_body).to include('reply' => 'It eats grass.', 'usable' => true)
    end

    it 'flags a handoff reply as not usable' do
      playground = instance_double(Ai::HubPlayground, call: { reply: 'Let me get a human.', handoff: true, trace: { rag_sources: [] } })
      allow(Ai::HubPlayground).to receive(:new).and_return(playground)

      post "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/#{record.id}/test_faq", headers: admin.create_new_auth_token

      expect(response.parsed_body['usable']).to be(false)
    end

    context 'with a per-gap limit' do
      let(:playground) { instance_double(Ai::HubPlayground, call: { reply: 'Answer', handoff: false, trace: { rag_sources: ['s'] } }) }
      let(:path) { "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/#{record.id}/test_faq" }

      before { allow(Ai::HubPlayground).to receive(:new).and_return(playground) }

      it 'saves each answer and blocks once the limit is reached' do
        allow(Ai::GapSettings).to receive(:for).and_return(Ai::GapSettings::DEFAULTS.merge('maxFaqTests' => 2))

        2.times { |i| post path, params: { question: "Q#{i}" }, headers: admin.create_new_auth_token }
        expect(response.parsed_body).to include('tests' => { 'used' => 2, 'limit' => 2 })
        expect(response.parsed_body['answers'].pluck('reply')).to eq(%w[Answer Answer])

        post path, params: { question: 'Q3' }, headers: admin.create_new_auth_token
        expect(response).to have_http_status(:unprocessable_entity)
        expect(record.reload.ai_analysis['faq_tests']).to eq(2)
      end

      it 'is unlimited when the limit is 0' do
        allow(Ai::GapSettings).to receive(:for).and_return(Ai::GapSettings::DEFAULTS.merge('maxFaqTests' => 0))

        4.times { |i| post path, params: { question: "Q#{i}" }, headers: admin.create_new_auth_token }

        expect(response).to have_http_status(:ok)
      end
    end

    it 'is not available to agents' do
      post "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/#{record.id}/test_faq", headers: agent.create_new_auth_token

      expect(response).to have_http_status(:unauthorized)
    end
  end

  it 'filters by status' do
    record.update!(status: 'resolved')

    get "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries",
        params: { status: 'open' }, headers: admin.create_new_auth_token

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['payload']).to be_empty
  end

  it 'filters by origin and exposes it' do
    playground = AiToolsAiUnansweredQuery.create!(account: account, question: 'Test Q', question_normalized: 'test q',
                                              reason: 'no_docs', origin: 'playground')

    get "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries",
        params: { origin: 'playground' }, headers: admin.create_new_auth_token

    expect(response.parsed_body['payload'].pluck('id')).to eq([playground.id])
    expect(response.parsed_body['payload'].first['origin']).to eq('playground')
  end

  it 'updates the gap status' do
    patch "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/#{record.id}",
          params: { ai_tools_ai_unanswered_query: { status: 'resolved' } },
          headers: admin.create_new_auth_token, as: :json

    expect(response).to have_http_status(:ok)
    expect(record.reload.status).to eq('resolved')
    expect(record.resolved_at).to be_present
    expect(record.resolved_by_id).to eq(admin.id)
  end

  it 'rejects agents' do
    get "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries",
        headers: agent.create_new_auth_token

    expect(response).to have_http_status(:unauthorized)
  end

  it 'does not expose another account record' do
    other_account = create(:account)
    other_record = AiToolsAiUnansweredQuery.create!(
      account: other_account,
      question: 'Private question',
      question_normalized: 'private question',
      reason: 'no_docs'
    )

    patch "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries/#{other_record.id}",
          params: { ai_tools_ai_unanswered_query: { status: 'resolved' } },
          headers: admin.create_new_auth_token, as: :json

    expect(response).to have_http_status(:not_found)
  end

  describe 'AI fix suggestions' do
    let(:base_url) { "/api/v1/accounts/#{account.id}/ai_tools_ai_unanswered_queries" }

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
      expect(AiToolsRagSource.where(account_id: account.id).first.value['source_type']).to eq('url')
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

      other = AiToolsAiUnansweredQuery.create!(account: account, question: 'Q2', question_normalized: 'q2', reason: 'no_context',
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
