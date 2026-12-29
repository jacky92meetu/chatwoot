require 'rails_helper'

RSpec.describe 'Super Admin AI packages', type: :request do
  let!(:super_admin) { create(:super_admin) }
  let!(:account) { create(:account) }
  let(:tenant) do
    AiToolsTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
  end

  before do
    tenant
    allow(Whatsapp::EvolutionClient).to receive(:configured?).and_return(false)
    AiToolsHubConfig.create!(
      account_id: account.id,
      config_type: 'setting',
      name: 'package_limit',
      default_value: {
        'name' => 'package_limit',
        'type' => 'setting',
        'value' => { 'ai_quota_mode' => 'cycle', 'ai_replies_month' => 10,
                     'rag_reindex_tokens_per_credit' => 100_000 }
      }
    )
  end

  it 'redirects unauthenticated visitors' do
    get '/super_admin/ai_packages'

    expect(response).to have_http_status(:redirect)
  end

  it 'renders package monitoring for authenticated super admins' do
    sign_in(super_admin, scope: :super_admin)

    get '/super_admin/ai_packages'

    expect(response).to have_http_status(:success)
    expect(response.body).to include('AI Packages', account.name, 'Renew now')
  end

  it 'shows the LLM cost and usage of the current cycle only' do
    sign_in(super_admin, scope: :super_admin)
    [{ role: 'chat', kind: 'chat', input_tokens: 1_000, output_tokens: 200, cost_usd: 0.0123, created_at: Time.current },
     { role: 'embedding', kind: 'embeddings', input_tokens: 500, output_tokens: 0, cost_usd: 0.0002, created_at: Time.current },
     { role: 'chat', kind: 'chat', input_tokens: 9_000, output_tokens: 0, cost_usd: 5, created_at: 40.days.ago }].each do |usage|
      AiToolsAiLlmUsage.create!(usage.merge(account_id: account.id))
    end

    get '/super_admin/ai_packages'

    expect(response.body).to include('LLM cost (cycle)', '$0.0125', '2 calls · 1,700 tokens')

    get '/super_admin/ai_packages.json'

    row = response.parsed_body['accounts'].find { |a| a['account_id'] == account.id }
    expect(row['llm_usage']).to eq('calls' => 2, 'input_tokens' => 1_500, 'output_tokens' => 200, 'cost_usd' => 0.0125)
  end

  describe 'AI cost calculator' do
    let(:starter) { AiTools::PackageCatalog.packages.find { |p| p.slug == 'starter' } }

    before do
      sign_in(super_admin, scope: :super_admin)
      allow(Ai::ModelPricing).to receive(:catalog).and_return({})
    end

    it 'adds the spoke call made at reply time to the reply cost' do
      base = { 'package_size' => '100', 'input_tokens' => '0', 'output_tokens' => '0', 'embedding_cost' => '0',
               'input_price' => '1', 'output_price' => '2', 'spoke_reply_input_tokens' => '1000', 'spoke_reply_output_tokens' => '500' }
      none = Ai::CostCalculator.new(base.merge('spoke_reply_pct' => '0')).result['cycle']['reply_cost']
      half = Ai::CostCalculator.new(base.merge('spoke_reply_pct' => '50')).result['cycle']['reply_cost']

      expect(none).to eq(0)
      expect(half).to be_within(1e-9).of(100 * 0.5 * (1000 * 1 + 500 * 2) / 1_000_000.0)
    end

    it 'computes cycle and credit results where RAG and gap fixes consume credits only in credit mode' do
      result = Ai::CostCalculator.new({ 'package_size' => '100', 'rag_tokens' => '20000', 'rag_reindexes' => '1', 'days' => '5',
                                        'rag_tokens_per_credit' => '50000', 'gap_fixes' => '1', 'gap_credits' => '1' }).result

      expect(result['cycle']['replies']).to eq(100)
      expect(result['credit']['replies']).to eq(100 - 2 - 5)
      expect(result['credit']['total']).to be < result['cycle']['total']
      priced = Ai::CostCalculator.new({ 'package_size' => '1000', 'price' => '10' }).result
      expect(priced['credit']['price_per_unit']).to eq(0.01)
    end

    it 'uses the package credits divided by credits per run when a per-day cap is 0' do
      calc = Ai::CostCalculator.new({ 'package_size' => '1000', 'days' => '30', 'gap_fixes' => '0', 'gap_credits' => '1', 'gap_cost' => '0.002',
                                      'playground_daily' => '0', 'playground_credits' => '0', 'spoke_daily' => '0', 'spoke_credits' => '2',
                                      'rag_reindexes' => '2' })

      expect(calc.monthly_runs).to include('gap' => 1000, 'playground' => 0, 'spoke' => 500, 'rag' => 2 * 30)
      expect(calc.result['cycle']['gap_cost']).to be_within(1e-9).of(2.0)
    end

    it 'adds the suggest and test charges to the credits charged per knowledge gap fix' do
      calc = Ai::CostCalculator.new({ 'package_size' => '1000', 'days' => '10', 'gap_fixes' => '2', 'gap_credits' => '1', 'gap_suggest_credits' => '1',
                                      'gap_faq_test_credits' => '1', 'gap_faq_tests' => '3', 'gap_draft_test_credits' => '2', 'gap_draft_tests' => '1' })

      expect(calc.result['credit']['gap_credits']).to eq(20 * (1 + 1 + 3 + 2))
    end

    it 'lets real usage override the submitted per-run costs, by average or peak, and keeps other typed values' do
      row = instance_double(Ai::UsageCostReport::Row, account_id: 1, account_name: 'Acme', replies: 0, playground_runs: 4, playground_cost: 0.002,
                                                       peak_run_cost: 0.001, spoke_runs: 0)
      report = instance_double(Ai::UsageCostReport, totals: row, rows: [row], month_start: Time.zone.today.beginning_of_month)
      allow(Ai::UsageCostReport).to receive(:new).and_return(report)

      get '/super_admin/ai_packages/cost_calculator', params: { real: '1', calc: { playground_cost: '0.003', package_size: '500' } }
      expect(response.body).to include('value="0.0005"').and include('value="500"')

      get '/super_admin/ai_packages/cost_calculator', params: { real: '1', real_basis: 'peak', real_account: '1', calc: { playground_cost: '0.003' } }
      expect(response.body).to include('value="0.001"').and include('Acme')
    end

    it 'hides provider, base URL, API key and routing from the calculator package settings' do
      get '/super_admin/ai_packages/cost_calculator'
      expect(response.body).not_to include('pkg[model.chat.api_key]', 'pkg[model.chat.base_url]', 'pkg[model.intent.routing]',
                                           'pkg[model.top_k]', 'pkg[model.deep.model]', 'pkg[spoke_describe_enabled]', 'pkg[cache_enabled]',
                                           'pkg[reindex_max_runs_per_day]', 'pkg[gap_max_analyses_per_day]',
                                           'pkg[reindex_cooldown_minutes]', 'pkg[reindex_schedule]',
                                           'pkg[spokes]', 'pkg[rag_sources]', 'pkg[rag_pages]', 'pkg[spoke_limit.maxRequestChars]')
      expect(response.body).to include('calc[deep_model]', 'calc[rag_reindexes]', 'calc[gap_fixes]')
    end

    it 'renders, saves, loads and deletes a scenario' do
      get '/super_admin/ai_packages/cost_calculator', params: { calc: { package_size: 250 } }
      expect(response.body).to include('AI Cost Calculator', 'value="250"')

      expect do
        post '/super_admin/ai_packages/save_cost_scenario', params: { name: 'Starter', calc: { package_size: 250 } }
      end.to change(AiToolsAiCostScenario, :count).by(1)
      scenario = AiToolsAiCostScenario.last
      expect(scenario.result['cycle']['replies']).to eq(250)

      get '/super_admin/ai_packages/cost_calculator', params: { scenario_id: scenario.id }
      expect(response.body).to include('Starter', 'value="250"')

      expect { delete "/super_admin/ai_packages/cost_scenarios/#{scenario.id}" }.to change(AiToolsAiCostScenario, :count).by(-1)
    end

    it 'updates the scenario with the same name instead of creating a new one' do
      post '/super_admin/ai_packages/save_cost_scenario', params: { name: 'Starter', calc: { package_size: 250 } }
      expect do
        post '/super_admin/ai_packages/save_cost_scenario', params: { name: ' starter ', calc: { package_size: 400 } }
      end.not_to change(AiToolsAiCostScenario, :count)
      expect(AiToolsAiCostScenario.last.result['cycle']['replies']).to eq(400)
    end

    it 'saves and loads the deep research model through the package model role' do
      post '/super_admin/ai_packages/save_cost_to_package',
           params: { package_id: starter.id, calc: { deep_model: 'vendor/deep' }, pkg: {} }

      expect(starter.reload.values['model.deep.model']).to eq('vendor/deep')

      get '/super_admin/ai_packages/cost_calculator', params: { package_id: starter.id, load: '1' }
      expect(response.body).to include('calc[deep_model]', 'value="vendor/deep"')
    end

    it 'does not save a scenario without a name' do
      expect { post '/super_admin/ai_packages/save_cost_scenario', params: { calc: { package_size: 1 } } }
        .not_to change(AiToolsAiCostScenario, :count)
    end
  end

  it 'renders the usage & cost report and CSV for super admins' do
    sign_in(super_admin, scope: :super_admin)
    AiToolsAiLlmUsage.create!(account_id: account.id, role: 'chat', cost_usd: 0.0123, created_at: Time.current)

    get '/super_admin/ai_packages/usage_report', params: { price: 0.05 }
    expect(response).to have_http_status(:success)
    expect(response.body).to include('AI Usage', account.name, '$0.0123', 'Margin')

    get '/super_admin/ai_packages/usage_report.csv'
    expect(response.media_type).to eq('text/csv')
    expect(response.body).to include('Total cost USD', account.name, 'Total')
  end

  it 'estimates the cost of the full package from the monthly cost per credit' do
    sign_in(super_admin, scope: :super_admin)
    start = Time.current.beginning_of_month
    ActiveRecord::Base.connection.execute(
      "INSERT INTO ai_tools_ai_usage_periods (account_id, period_start, period_end, used, created_at, updated_at) " \
      "VALUES (#{account.id}, '#{start.utc.iso8601}', '#{start.next_month.utc.iso8601}', 2, now(), now())"
    )
    AiToolsAiLlmUsage.create!(account_id: account.id, role: 'chat', cost_usd: 0.02, created_at: Time.current)

    row = Ai::UsageCostReport.new.rows.find { |r| r.account_id == account.id }

    expect(row.package_credits).to eq(10)
    expect(row.package_total_cost).to be_within(1e-9).of(0.1)

    get '/super_admin/ai_packages/usage_report'
    expect(response.body).to include('Package Total Cost', 'data-usage-detail="' + account.id.to_s + '"', '$0.1000')
  end

  it 'uses the most expensive daily cost per credit for the full package estimate' do
    first_day = Time.current.beginning_of_month + 2.hours
    ActiveRecord::Base.connection.execute(
      "INSERT INTO ai_tools_ai_usage_periods (account_id, period_start, period_end, used, created_at, updated_at) " \
      "VALUES (#{account.id}, '#{first_day.utc.iso8601}', '#{first_day.next_month.utc.iso8601}', 2, now(), now())"
    )
    AiToolsAiLlmUsage.create!(account_id: account.id, role: 'chat', cost_usd: 0.01, created_at: first_day)
    AiToolsAiLlmUsage.create!(account_id: account.id, role: 'chat', cost_usd: 0.04, created_at: first_day + 1.day)
    [first_day, first_day, first_day + 1.day].each do |at|
      ActiveRecord::Base.connection.execute(
        "INSERT INTO ai_tools_chat_history (account_id, conversation_id, role, content, created_at) VALUES (#{account.id}, 1, 'assistant', 'a', '#{at.utc.iso8601}')"
      )
    end

    row = Ai::UsageCostReport.new.rows.find { |r| r.account_id == account.id }

    expect(row.max_cost_per_credit).to be > row.cost_per_credit
  end

  it 'returns the AI usage summary as JSON for one account' do
    sign_in(super_admin, scope: :super_admin)
    AiToolsAiActionCharge.create!(account_id: account.id, action: 'spoke_describe', credits: 2, mode: 'cycle', created_at: Time.current)

    get "/super_admin/ai_packages/#{account.id}/ai_usage"

    expect(response).to have_http_status(:success)
    expect(response.parsed_body['action_credits']).to include('spoke_describe' => 2)
    expect(response.parsed_body['costs']).to be_present
    expect(response.parsed_body['costs']).to include('spoke_describe')
  end

  it 'returns the package monitor as JSON' do
    sign_in(super_admin, scope: :super_admin)

    get '/super_admin/ai_packages.json'

    expect(response).to have_http_status(:success)
    payload = response.parsed_body
    expect(payload['summary']['accounts']).to be >= 1
    expect(payload['accounts'].first).to include('account_name' => account.name, 'mode' => 'cycle')
  end

  it 'shows the AI status column and toggles AI availability' do
    sign_in(super_admin, scope: :super_admin)

    get '/super_admin/ai_packages'
    expect(response.body).to include('AI Status', 'Enabled')

    expect do
      post "/super_admin/ai_packages/#{account.id}/toggle_ai", params: { enabled: 'false' }
    end.to change { Ai::Availability.enabled?(account.id) }.from(true).to(false)
    expect(response).to redirect_to(super_admin_ai_packages_path)
    expect(flash[:notice]).to include('disabled')

    get '/super_admin/ai_packages'
    expect(response.body).to include('Disabled')

    post "/super_admin/ai_packages/#{account.id}/toggle_ai", params: { enabled: 'true' }
    expect(Ai::Availability.enabled?(account.id)).to be(true)
  end

  it 'serves and updates AI availability through the AI Hub API' do
    sign_in(super_admin, scope: :super_admin)

    get "/super_admin/ai_packages/#{account.id}/ai_availability"
    expect(response).to have_http_status(:success)
    expect(response.parsed_body).to eq('ai_enabled' => true)

    patch "/super_admin/ai_packages/#{account.id}/ai_availability", params: { enabled: false }, as: :json
    expect(response).to have_http_status(:success)
    expect(response.parsed_body).to eq('ai_enabled' => false)
    expect(Ai::Availability.enabled?(account.id)).to be(false)
  end

  it 'filters the account table by mode' do
    sign_in(super_admin, scope: :super_admin)

    get '/super_admin/ai_packages', params: { mode: 'credit' }

    expect(response).to have_http_status(:success)
    expect(response.body).to include('No accounts found.')
  end

  it 'renews an account through the super admin page' do
    sign_in(super_admin, scope: :super_admin)

    expect do
      post "/super_admin/ai_packages/#{account.id}/renew"
    end.to change(AiToolsAiPackageRenewal, :count).by(1)

    expect(response).to redirect_to(super_admin_ai_packages_path)
    expect(flash[:notice]).to include('usage reset')
  end

  it 'renews an account with a new billing period start date' do
    sign_in(super_admin, scope: :super_admin)
    start_date = Date.yesterday.iso8601
    next_reset = (Date.yesterday >> 1).iso8601

    post "/super_admin/ai_packages/#{account.id}/renew", params: { renewal_date: start_date }

    expect(response).to redirect_to(super_admin_ai_packages_path)
    expect(flash[:notice]).to include('New period starts')
    expect(AiTools::Limits.setting_values(account.id)).to include(
      'billing_period_start_on' => start_date,
      'billing_cycle_anchor_on' => next_reset
    )
  end

  it 'renders the account-specific AI Hub settings page' do
    sign_in(super_admin, scope: :super_admin)

    get "/super_admin/ai_packages/#{account.id}/ai_hub"

    expect(response).to have_http_status(:success)
    expect(response.body).to include('AI Hub', account.name, 'Manage this account')
    expect(response.body).to include('accountId', 'AiHubIndex')
  end

  it 'serves account Hub Configs through the Super Admin API' do
    sign_in(super_admin, scope: :super_admin)

    get "/super_admin/ai_packages/#{account.id}/hub_configs", as: :json

    expect(response).to have_http_status(:success)
    expect(response.parsed_body).to be_an(Array)
    expect(response.parsed_body.first).to include('name' => 'package_limit')
  end

  it 'keeps RAG sources out of Hub Configs' do
    AiToolsRagSource.create!(account: account, name: 'main_site',
                         default_value: { 'type' => 'rag_site', 'url' => 'https://example.com' })
    sign_in(super_admin, scope: :super_admin)

    get "/super_admin/ai_packages/#{account.id}/hub_configs", as: :json

    expect(response.parsed_body.pluck('config_type')).not_to include('rag_site')
  end

  it 'updates account Hub Configs through the Super Admin API' do
    config = AiToolsHubConfig.find_by!(account_id: account.id, name: 'package_limit')
    sign_in(super_admin, scope: :super_admin)
    value = { name: 'package_limit', type: 'setting', value: { ai_quota_mode: 'credit' } }

    patch "/super_admin/ai_packages/#{account.id}/hub_configs/#{config.id}",
          params: { ai_tools_hub_config: { description: 'Managed from AI Packages', value: value } }, as: :json

    expect(response).to have_http_status(:success)
    expect(config.reload.description).to eq('Managed from AI Packages')
    expect(config.value).to eq(value.deep_stringify_keys)
  end

  it 'updates the allowed API hosts setting and the SSRF allowlist' do
    setting = AiToolsHubConfig.create!(
      account_id: account.id,
      config_type: 'setting',
      name: 'spokeAllowedHosts',
      default_value: { name: 'spokeAllowedHosts', type: 'setting', value: [] }
    )
    sign_in(super_admin, scope: :super_admin)
    allowed = { name: 'spokeAllowedHosts', type: 'setting', value: ['openapi-test-api'] }

    patch "/super_admin/ai_packages/#{account.id}/hub_configs/#{setting.id}",
          params: { ai_tools_hub_config: { value: allowed, default_value: allowed } }, as: :json

    expect(response).to have_http_status(:success)
    expect(setting.reload.value['value']).to eq(['openapi-test-api'])
    expect(AiTools::SpokeUrlGuard.allowed?('http://openapi-test-api:8080/openapi.json',
                                       account_id: account.id)).to be(true)

    empty = { name: 'spokeAllowedHosts', type: 'setting', value: [] }
    patch "/super_admin/ai_packages/#{account.id}/hub_configs/#{setting.id}",
          params: { ai_tools_hub_config: { value: empty, default_value: empty } }, as: :json

    expect(AiTools::SpokeUrlGuard.allowed?('http://openapi-test-api:8080/openapi.json',
                                       account_id: account.id)).to be(false)
  end

  it 'serves account quota data through the Super Admin API' do
    sign_in(super_admin, scope: :super_admin)

    get "/super_admin/ai_packages/#{account.id}/ai_quota", as: :json

    expect(response).to have_http_status(:success)
    expect(response.parsed_body).to include('mode')
  end

  it 'adds credits through the Super Admin API' do
    sign_in(super_admin, scope: :super_admin)

    post "/super_admin/ai_packages/#{account.id}/ai_credits",
         params: { ai_credit: { amount: 5, note: 'Superadmin top-up' } }, as: :json

    expect(response).to have_http_status(:created)
    expect(response.parsed_body).to include('balance' => 5)
  end

  it 'sets credits exactly through the Super Admin API' do
    sign_in(super_admin, scope: :super_admin)

    post "/super_admin/ai_packages/#{account.id}/ai_credits_set",
         params: { ai_credit_set: { target_balance: 0 } }, as: :json

    expect(response).to have_http_status(:success)
    expect(response.parsed_body).to include('balance' => 0)
  end

  it 'sets credits exactly through the super admin page' do
    sign_in(super_admin, scope: :super_admin)

    expect do
      post "/super_admin/ai_packages/#{account.id}/set_credits", params: { target_balance: -5 }
    end.to change(AiToolsAiCreditTransaction, :count).by(1)

    expect(response).to redirect_to(super_admin_ai_packages_path)
    expect(AiToolsAiCreditAccount.find_by(account_id: account.id).balance).to eq(-5)
    expect(AiToolsAiCreditTransaction.last).to have_attributes(reason: 'manual_set', target_balance: -5,
                                                           balance_after: -5)
  end

  it 'removes orphan Evolution instances through the super admin page' do
    cleanup = instance_double(Whatsapp::OrphanInstanceCleanup, preview: [{ name: 'orphan' }], purge!: ['orphan'])
    allow(Whatsapp::OrphanInstanceCleanup).to receive(:new).and_return(cleanup)
    sign_in(super_admin, scope: :super_admin)

    post '/super_admin/ai_packages/cleanup_whatsapp_instances'

    expect(response).to redirect_to(super_admin_ai_packages_path)
    expect(flash[:notice]).to include('Removed 1 orphan')
  end

  describe 'Gap fix feature' do
    let(:feature_url) { "/super_admin/ai_packages/#{account.id}/gap_feature" }

    before do
      AiToolsHubConfig.where(account_id: account.id, name: %w[gapFixEnabled gapAutoFixEnabled knowledge_gap_ai]).delete_all
      sign_in(super_admin, scope: :super_admin)
    end

    it 'defaults to enabled with no charge' do
      get feature_url

      expect(response.parsed_body).to include('gap_fix_enabled' => true, 'gap_auto_fix_enabled' => true,
                                              'approve_charge_credits' => 0)
    end

    it 'shows the AI spend to the superadmin' do
      AiToolsAiUnansweredQuery.create!(account: account, question: 'q', question_normalized: 'q', reason: 'no_context',
                                   analysis_cost_usd: 0.5, analysed_at: Time.current, fix_credits_charged: 2)

      get feature_url

      expect(response.parsed_body).to include('analysis_cost_usd' => 0.5, 'analyses_count' => 1, 'credits_charged' => 2)
    end

    it 'saves the switches and the approve charge' do
      patch feature_url, params: { gap_fix_enabled: false, gap_auto_fix_enabled: false, approve_charge_credits: 5 }, as: :json

      expect(response.parsed_body).to include('gap_fix_enabled' => false, 'gap_auto_fix_enabled' => false,
                                              'approve_charge_credits' => 5)
      expect(Ai::GapFeature.auto_fix_enabled?(account.id)).to be(false)
    end

    it 'saves the analysis settings' do
      patch feature_url, params: { settings: { model: 'x/y', maxAnalysesPerDay: 7, deepResearch: true } }, as: :json

      expect(response.parsed_body['settings']).to include('model' => 'x/y', 'maxAnalysesPerDay' => 7, 'deepResearch' => true)
    end

    it 'rejects an invalid charge' do
      patch feature_url, params: { approve_charge_credits: -1 }, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'Re-index wait time' do
    let(:url) { "/super_admin/ai_packages/#{account.id}/reindex_cooldown" }

    before { sign_in(super_admin, scope: :super_admin) }

    it 'defaults to 5 minutes and saves a new value' do
      get url
      expect(response.parsed_body['reindex_cooldown_minutes']).to eq(5)

      patch url, params: { reindex_cooldown_minutes: 15 }, as: :json
      expect(response.parsed_body['reindex_cooldown_minutes']).to eq(15)
    end

    it 'saves the daily re-index run limit, defaulting to no limit' do
      get url
      expect(response.parsed_body['reindex_max_runs_per_day']).to eq(0)

      patch url, params: { reindex_cooldown_minutes: 5, reindex_max_runs_per_day: 3 }, as: :json
      expect(response.parsed_body['reindex_max_runs_per_day']).to eq(3)
    end

    it 'rejects an invalid value' do
      patch url, params: { reindex_cooldown_minutes: -1 }, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'Re-index schedule' do
    let(:url) { "/super_admin/ai_packages/#{account.id}/reindex_schedule" }

    before { sign_in(super_admin, scope: :super_admin) }

    it 'defaults to off and saves a schedule the dispatch job understands' do
      get url
      expect(response.parsed_body['reindex_schedule']).to eq('off')

      patch url, params: { reindex_schedule: 'weekly' }, as: :json
      expect(response.parsed_body['reindex_schedule']).to eq('weekly')
      expect(Ai::RagReindexDispatchJob::INTERVALS).to have_key(Ai::ReindexSchedule.value(account.id))
    end

    it 'rejects an unknown schedule' do
      patch url, params: { reindex_schedule: 'minutely' }, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'AI cache' do
    let(:cache_url) { "/super_admin/ai_packages/#{account.id}/ai_cache" }

    before do
      AiToolsHubConfig.where(account_id: account.id, name: %w[cacheEnabled cacheExpiryHours]).delete_all
      ActiveRecord::Base.connection.execute(
        "INSERT INTO ai_tools_qa_cache (account_id, question_hash, question_text, answer) VALUES (#{account.id}, 'h', 'q', 'answer')"
      )
      sign_in(super_admin, scope: :super_admin)
    end

    it 'reports defaults, entry count and size' do
      get cache_url

      expect(response.parsed_body).to include('cache_enabled' => true, 'cache_expiry_hours' => 168, 'entries' => 1)
      expect(response.parsed_body['size_bytes']).to be > 0
    end

    it 'saves the enabled flag and expiry' do
      patch cache_url, params: { cache_enabled: false, cache_expiry_hours: 6 }, as: :json

      expect(response.parsed_body).to include('cache_enabled' => false, 'cache_expiry_hours' => 6)
    end

    it 'rejects an invalid expiry' do
      patch cache_url, params: { cache_expiry_hours: 0 }, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'clears the account cache' do
      delete cache_url

      expect(response.parsed_body).to include('cleared' => 1, 'entries' => 0, 'size_bytes' => 0)
    end
  end

  describe 'model providers' do
    before do
      AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                           default_value: { 'embeddingModel' => 'm1', 'chatModel' => 'm2', 'topK' => 4 })
    end

    it 'requires a super admin' do
      get "/super_admin/ai_packages/#{account.id}/model_providers", as: :json

      expect(response).to have_http_status(:unauthorized)
    end

    it 'saves keys write-only and hides the setting from Hub Configs' do
      sign_in(super_admin, scope: :super_admin)

      patch "/super_admin/ai_packages/#{account.id}/model_providers", as: :json,
                                                                      params: { roles: { chat: { provider: 'openai', api_key: 'sk-x' } } }
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include('sk-x')

      get "/super_admin/ai_packages/#{account.id}/hub_configs", as: :json
      expect(response.parsed_body.pluck('name')).not_to include('modelProviders')
    end

    it 'saves the deep research model in its own model-provider role' do
      sign_in(super_admin, scope: :super_admin)

      patch "/super_admin/ai_packages/#{account.id}/model_providers", as: :json,
                                                                      params: { roles: { deep: { provider: 'openrouter', routing: 'floor', model: 'x/deep' } } }

      expect(response).to have_http_status(:ok)
      expect(Ai::ModelProviders.roles(account.id).dig('deep', 'model')).to eq('x/deep')
      expect(response.parsed_body.dig('roles', 'deep', 'model')).to eq('x/deep')
    end

    it 'rejects an invalid provider' do
      sign_in(super_admin, scope: :super_admin)

      patch "/super_admin/ai_packages/#{account.id}/model_providers", as: :json, params: { roles: { chat: { provider: 'nope' } } }

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'AI action charges' do
    before { sign_in(super_admin, scope: :super_admin) }

    it 'reads and updates per-action credit charges' do
      url = "/super_admin/ai_packages/#{account.id}/ai_action_charges"

      get url
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['charges']).to include('spoke_describe' => 0, 'gap_suggest' => 0)

      patch url, params: { charges: { spoke_describe: 2, gap_suggest: 3 } }, as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['charges']).to include('spoke_describe' => 2, 'gap_suggest' => 3)
      expect(Ai::ActionCharges.amount_for(account.id, 'spoke_describe')).to eq(2)
    end

    it 'rejects invalid action charges' do
      patch "/super_admin/ai_packages/#{account.id}/ai_action_charges",
            params: { charges: { gap_suggest: -1 } }, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'AI Hub labelled settings' do
    before do
      AiToolsHubConfig.create!(account: account, config_type: 'setting', name: 'aiBotEnabled',
                           default_value: { 'name' => 'aiBotEnabled', 'type' => 'setting', 'value' => true })
      AiToolsHubConfig.create!(account: account, config_type: 'instruction', name: 'global_system_prompt',
                           default_value: { 'name' => 'global_system_prompt', 'type' => 'instruction', 'text' => 'Old prompt' })
      AiToolsHubConfig.create!(account: account, config_type: 'instruction', name: 'rag_answer_rules',
                           default_value: { 'name' => 'rag_answer_rules', 'type' => 'instruction', 'text' => 'Old RAG rules' })
      AiToolsHubConfig.create!(account: account, config_type: 'message', name: 'greeting',
                           default_value: { 'name' => 'greeting', 'type' => 'message', 'intent' => 'Old instruction',
                                            'fallback' => 'Old fallback' })
      AiToolsHubConfig.create!(account: account, config_type: 'intent', name: 'greeting',
                           default_value: { 'name' => 'greeting', 'type' => 'intent', 'description' => 'Old greeting',
                                            'keywords' => ['hi'], 'directMessage' => 'greeting' })
      sign_in(super_admin, scope: :super_admin)
    end

    it 'updates the assistant display name, global prompt and RAG rules' do
      patch "/super_admin/ai_packages/#{account.id}/assistant_settings", as: :json,
                                                                         params: { show_name: 'Petopia AI', global_system_prompt: 'New prompt',
                                                                                   rag_answer_rules: 'New RAG rules' }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('show_name' => 'Petopia AI', 'global_system_prompt' => 'New prompt',
                                              'rag_answer_rules' => 'New RAG rules')
      expect(Ai::AssistantSettings.show_name(account.id)).to eq('Petopia AI')
      expect(Ai::AssistantSettings.global_system_prompt(account.id)).to eq('New prompt')
      expect(Ai::AssistantSettings.rag_answer_rules(account.id)).to eq('New RAG rules')
    end

    it 'updates router messages and built-in intents' do
      patch "/super_admin/ai_packages/#{account.id}/message_settings", as: :json,
                                                                      params: { messages: [{ name: 'greeting', intent: 'New instruction',
                                                                                             fallback: 'New fallback', is_active: true }] }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig('messages', 0)).to include('fallback' => 'New fallback',
                                                                 'intent' => 'New instruction')

      patch "/super_admin/ai_packages/#{account.id}/builtin_intent_settings", as: :json,
                                                                             params: { intents: [{ name: 'greeting', description: 'New greeting',
                                                                                                   keywords: ['hello', 'hola'], directMessage: 'greeting',
                                                                                                   is_active: true }] }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body.dig('intents', 0)).to include('description' => 'New greeting',
                                                                 'keywords' => %w[hello hola])
    end

    it 'updates behaviour, package limits, OpenRouter, allowed hosts and PII settings' do
      patch "/super_admin/ai_packages/#{account.id}/behavior_settings", as: :json,
                                                                       params: { behavior: { maxAnswerChars: 6000, maxAnswerTokens: 600,
                                                                                             showAiDisclaimer: true } }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['behavior']).to include('maxAnswerChars' => 6000, 'maxAnswerTokens' => 600,
                                                          'showAiDisclaimer' => true)

      patch "/super_admin/ai_packages/#{account.id}/package_limit_settings", as: :json,
                                                                             params: { values: { spokes: 5, keyword_rules: 100,
                                                                                                 ai_quota_mode: 'credit' } }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['values']).to include('spokes' => 5, 'keyword_rules' => 100, 'ai_quota_mode' => 'credit')

      patch "/super_admin/ai_packages/#{account.id}/openrouter_settings", as: :json,
                                                                          params: { api_key: 'sk-test', base_url: 'https://openrouter.example/v1' }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('api_key_configured' => true, 'base_url' => 'https://openrouter.example/v1')
      expect(response.body).not_to include('sk-test')

      patch "/super_admin/ai_packages/#{account.id}/openrouter_settings", as: :json, params: { clear: true }
      expect(response.parsed_body).to include('api_key_configured' => false)

      patch "/super_admin/ai_packages/#{account.id}/spoke_allowed_hosts", as: :json,
                                                                          params: { hosts: ['Example.com', 'api.example.com'] }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['hosts']).to eq(%w[example.com api.example.com])

      patch "/super_admin/ai_packages/#{account.id}/pii_settings", as: :json, params: { pii_guard_feature_enabled: true }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['pii_guard_feature_enabled']).to be(true)
      expect(Ai::PiiSettings.feature_enabled?(account.id)).to be(true)
      expect(Ai::PiiSettings.enabled?(account.id)).to be(false)

      patch "/super_admin/ai_packages/#{account.id}/rate_limit_settings", as: :json,
                                                                          params: { rate_limit: { enabled: true, requests_per_minute: 60,
                                                                                                  max_concurrent: 4 } }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['rate_limit']).to include('enabled' => true, 'requests_per_minute' => 60,
                                                            'max_concurrent' => 4)
    end

    it 'reads and updates debug logging' do
      AiToolsHubConfig.create!(account: account, config_type: 'setting', name: 'is_debug',
                           default_value: { 'name' => 'is_debug', 'type' => 'setting', 'value' => false })

      get "/super_admin/ai_packages/#{account.id}/debug_settings", as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('is_debug' => false)

      patch "/super_admin/ai_packages/#{account.id}/debug_settings", as: :json, params: { is_debug: true }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('is_debug' => true)
      expect(Ai::DebugSettings.enabled?(account.id)).to be(true)
    end
  end

  describe 'rag image settings' do
    before do
      AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                           default_value: { 'embeddingModel' => 'm1', 'chatModel' => 'm2', 'topK' => 4 })
    end

    it 'requires a super admin' do
      get "/super_admin/ai_packages/#{account.id}/rag_image_settings", as: :json

      expect(response).to have_http_status(:unauthorized)
    end

    it 'reads and updates the image settings' do
      sign_in(super_admin, scope: :super_admin)

      get "/super_admin/ai_packages/#{account.id}/rag_image_settings", as: :json
      expect(response.parsed_body['image']).to include('enabled' => true, 'mode' => 'vision')

      patch "/super_admin/ai_packages/#{account.id}/rag_image_settings", as: :json,
                                                                         params: { image: { enabled: 'false', mode: 'alt', max_images_per_page: 4 } }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['image']).to include('enabled' => false, 'mode' => 'alt', 'max_images_per_page' => 4)
    end

    it 'rejects an invalid mode' do
      sign_in(super_admin, scope: :super_admin)

      patch "/super_admin/ai_packages/#{account.id}/rag_image_settings", as: :json, params: { image: { mode: 'bogus' } }

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'RAG settings are config-only' do
    before do
      AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                           default_value: { 'embeddingModel' => 'm1', 'chatModel' => 'm2', 'topK' => 4 })
      conn = AiToolsRagRun.connection
      vector = "[#{Array.new(4096, 0.1).join(',')}]"
      conn.execute(
        'INSERT INTO ai_tools_rag_pages (account_id, url, site, content_hash, chunk_count) ' \
        "VALUES (#{account.id}, 'file://keep#page=1', 'file://keep#page=1', 'hash', 1)"
      )
      conn.execute(
        %(INSERT INTO ai_tools_docs (account_id, "pageContent", metadata, embedding) VALUES ) +
        %((#{account.id}, 'keep', '{"source":"file://keep#page=1","site":"file://keep#page=1"}'::jsonb, '#{vector}'::vector))
      )
      sign_in(super_admin, scope: :super_admin)
    end

    it 'never changes indexed data or starts a re-index from a super admin setting update' do
      snapshot = lambda do
        conn = AiToolsRagRun.connection
        [
          conn.select_value("SELECT count(*) FROM ai_tools_docs WHERE account_id = #{account.id}").to_i,
          conn.select_value("SELECT count(*) FROM ai_tools_rag_pages WHERE account_id = #{account.id}").to_i,
          AiToolsRagRun.where(account_id: account.id).count
        ]
      end
      before = snapshot.call
      expect(AiTools::RagIndexer).not_to receive(:new)
      expect(Ai::RagIndexJob).not_to receive(:perform_later)

      expect do
        patch "/super_admin/ai_packages/#{account.id}/rag_image_settings", as: :json, params: { image: { enabled: 'false' } }
        patch "/super_admin/ai_packages/#{account.id}/rag_media_settings", as: :json, params: { media: { video_enabled: 'true' } }
        patch "/super_admin/ai_packages/#{account.id}/rag_upload_settings", as: :json,
                                                                           params: { local_upload: { max_file_bytes: 5.megabytes } }
        patch "/super_admin/ai_packages/#{account.id}/reindex_cooldown", as: :json, params: { reindex_cooldown_minutes: 15 }
        patch "/super_admin/ai_packages/#{account.id}/reindex_schedule", as: :json, params: { reindex_schedule: 'daily' }
        patch "/super_admin/ai_packages/#{account.id}/model_providers", as: :json,
                                                                        params: { engine: { embeddingModel: 'new/embedding-model' } }
      end.not_to change { snapshot.call }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['reindex_required']).to be(true)
      expect(snapshot.call).to eq(before)
      expect(Ai::RagImageSettings.enabled?(account.id)).to be(false)
    end
  end

  describe 'RAG local upload settings' do
    before do
      AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                           default_value: { 'embeddingModel' => 'm1', 'chatModel' => 'm2', 'topK' => 4 })
    end

    it 'requires a super admin' do
      get "/super_admin/ai_packages/#{account.id}/rag_upload_settings", as: :json

      expect(response).to have_http_status(:unauthorized)
    end

    it 'reads and updates the local upload limits' do
      sign_in(super_admin, scope: :super_admin)

      get "/super_admin/ai_packages/#{account.id}/rag_upload_settings", as: :json
      expect(response.parsed_body['local_upload']).to include(
        'max_file_bytes' => 10.megabytes, 'max_text_bytes' => 2.megabytes
      )

      patch "/super_admin/ai_packages/#{account.id}/rag_upload_settings", as: :json,
                                                                          params: { local_upload: { max_file_bytes: 5.megabytes, max_text_bytes: 1.megabyte } }
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['local_upload']).to include(
        'max_file_bytes' => 5.megabytes, 'max_text_bytes' => 1.megabyte
      )
    end

    it 'rejects invalid limits' do
      sign_in(super_admin, scope: :super_admin)

      patch "/super_admin/ai_packages/#{account.id}/rag_upload_settings", as: :json,
                                                                          params: { local_upload: { max_file_bytes: 0 } }

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
