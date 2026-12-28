require 'rails_helper'

RSpec.describe Ai::UsageSummary do
  let(:account) { create(:account) }

  before do
    AiToolsTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
    AiToolsHubConfig.create!(
      account_id: account.id,
      config_type: 'setting',
      name: 'package_limit',
      default_value: { 'name' => 'package_limit', 'type' => 'setting', 'value' => { 'ai_quota_mode' => 'cycle' } }
    )
  end

  it 'returns credits, usage counts and provider costs when requested' do
    now = Time.current
    AiToolsAiActionCharge.create!(account_id: account.id, action: 'playground', credits: 4, mode: 'cycle', created_at: now)
    AiToolsAiActionCharge.create!(account_id: account.id, action: 'spoke_describe', credits: 2, mode: 'cycle', created_at: now)
    AiToolsAiActionCharge.create!(account_id: account.id, action: 'gap_faq_test', credits: 1, mode: 'cycle', created_at: now)
    AiToolsAiLlmUsage.create!(account_id: account.id, role: 'chat', source: 'gap_faq_test', cost_usd: 0.004, created_at: now)
    AiToolsAiPlaygroundRun.create!(account_id: account.id, cost_usd: 0.006, llm_calls: 1, created_at: now)

    summary = described_class.for(account.id, include_cost: true)

    expect(summary[:action_credits]).to include('playground' => 4, 'spoke_describe' => 2, 'gap_faq_test' => 1)
    expect(summary[:action_credits_total]).to eq(7)
    expect(summary[:features]).to include(
      playground: include(count: 1, credits: 4, cost_usd: 0.006),
      spoke_describe: include(count: 0, credits: 2),
      gap_tests: include(count: 1, credits: 1, cost_usd: 0.004)
    )
    expect(summary[:costs]).to include(gap_tests: 0.004, playground: 0.006, playground_runs: 1)
  end

  it 'returns the active cycle dates in the billing timezone and the chosen dates for a custom range' do
    travel_to Time.utc(2026, 12, 28, 5) do
      AiToolsHubConfig.find_by!(account_id: account.id, name: 'package_limit').update!(
        default_value: { 'name' => 'package_limit', 'type' => 'setting',
                         'value' => { 'ai_quota_mode' => 'cycle', 'billing_timezone' => 'Asia/Kuala_Lumpur',
                                      'billing_period_start_on' => '2026-12-24', 'billing_period_end_on' => '2027-01-31' } }
      )

      expect(described_class.for(account.id)).to include(period_start_on: '2026-12-24', period_end_on: '2027-01-31')
      expect(described_class.for(account.id, start_date: '2026-12-01', end_date: '2026-12-05'))
        .to include(period_start_on: '2026-12-01', period_end_on: '2026-12-05')
    end
  end

  it 'returns the rolling 24 hour limits and the progress toward the next RAG credit' do
    Ai::GapSettings.update!(account.id, 'maxAnalysesPerDay' => 100)
    Ai::ReindexCooldown.update_max_runs!(account.id, 10)
    Ai::SpokeDescribeFeature.update!(account.id, max_per_day: 50)
    AiToolsAiLlmUsage.create!(account_id: account.id, role: 'chat', source: 'spoke_describe', created_at: Time.current)
    source = AiToolsRagSource.create!(account: account, name: 'docs', default_value: { 'type' => 'rag_site', 'url' => 'https://example.com' })
    usage = AiTools::RagReindexQuota.file_usage_for(account.id, source, 'doc.pdf')
    AiTools::RagReindexQuota.record_tokens!(account_id: account.id, tokens: 1200, usage: usage)

    summary = described_class.for(account.id)

    expect(summary[:gap_analysis_daily]).to include(limit: 100, used: 0)
    expect(summary[:rag_reindex_daily]).to include(limit: 10, used: 0)
    expect(summary[:spoke_describe_daily]).to include(limit: 50, used: 1)
    expect(summary[:rag_next_credit]).to eq(pending_tokens: 1200, tokens_per_credit: 50_000, free: false)
  end

  it 'omits all provider cost fields for account-scoped summaries' do
    AiToolsAiPlaygroundRun.create!(account_id: account.id, cost_usd: 0.006, llm_calls: 1, created_at: Time.current)

    summary = described_class.for(account.id)

    expect(summary).not_to have_key(:costs)
    expect(summary[:features][:playground]).not_to have_key(:cost_usd)
  end
end
