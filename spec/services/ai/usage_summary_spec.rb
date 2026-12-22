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

  it 'omits all provider cost fields for account-scoped summaries' do
    AiToolsAiPlaygroundRun.create!(account_id: account.id, cost_usd: 0.006, llm_calls: 1, created_at: Time.current)

    summary = described_class.for(account.id)

    expect(summary).not_to have_key(:costs)
    expect(summary[:features][:playground]).not_to have_key(:cost_usd)
  end
end
