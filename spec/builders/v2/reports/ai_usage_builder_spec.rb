require 'rails_helper'

RSpec.describe V2::Reports::AiUsageBuilder do
  let(:account) { create(:account) }
  let(:since_time) { Time.utc(2026, 12, 1, 0) }
  let(:until_time) { Time.utc(2026, 12, 10, 23) }
  let(:params) do
    { since: since_time.to_i.to_s, until: until_time.to_i.to_s, group_by: 'day', timezone_offset: '0' }
  end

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
      default_value: { 'name' => 'package_limit', 'type' => 'setting', 'value' => { 'ai_quota_mode' => 'credit', 'credit_expiry_days' => 30 } }
    )
    AiToolsAiCreditAccount.create!(account_id: account.id, balance: 7)
  end

  it 'reports knowledge gap fix credits separately and includes them in credits used' do
    AiToolsAiCreditTransaction.create!(account_id: account.id, delta: -3, balance_after: 7, reason: 'knowledge_gap_fix', created_at: Time.utc(2026, 12, 3, 10))
    AiToolsAiCreditTransaction.create!(account_id: account.id, delta: -1, balance_after: 6, reason: 'usage', created_at: Time.utc(2026, 12, 3, 11))

    AiToolsAiUnansweredQuery.create!(account: account, question: 'q', question_normalized: 'q', reason: 'no_docs',
                                 fix_credits_charged: 3, analysed_at: Time.utc(2026, 12, 3, 10))

    summary = described_class.new(account, params).build[:summary]

    expect(summary).to include(gap_fix_credits_used: 3, credits_used: 4, reply_credits_used: 1, range_credits_used: 4)
  end

  it 'uses the current cycle counter for reply credits only when the selected range covers the cycle' do
    allow(AiTools::AiQuota).to receive(:status).and_return(
      mode: 'cycle', enabled: true, unlimited: true, used: 30, limit: nil, remaining: nil,
      period_start: Time.utc(2026, 12, 1).iso8601, period_end: Time.utc(2027, 1, 1).iso8601
    )
    AiToolsAiUnansweredQuery.create!(account: account, question: 'q', question_normalized: 'q', reason: 'no_docs',
                                 fix_credits_charged: 5, analysed_at: Time.utc(2026, 12, 3, 10))

    covered = described_class.new(account, params.merge(until: Time.utc(2027, 1, 2).to_i.to_s)).build[:summary]
    partial = described_class.new(account, params).build[:summary]

    expect(covered).to include(gap_fix_credits_used: 5, reply_credits_used: 25, range_credits_used: 30)
    expect(partial).to include(reply_credits_used: 0, range_credits_used: 5)
  end

  it 'reports knowledge gap fix credits in cycle mode, where there is no credit ledger' do
    AiToolsHubConfig.where(account_id: account.id, name: 'package_limit').destroy_all
    AiToolsAiUnansweredQuery.create!(account: account, question: 'q', question_normalized: 'q', reason: 'no_docs',
                                 fix_credits_charged: 2, analysed_at: Time.utc(2026, 12, 4, 10))

    result = described_class.new(account, params).build

    expect(result[:summary][:gap_fix_credits_used]).to eq(2)
    expect(result[:series].map { |row| row[:gap_fix_credits_used] }).to eq([2])
  end

  it 'reports usage breakdown counts and credits without provider costs' do
    AiToolsAiActionCharge.create!(account_id: account.id, action: 'playground', credits: 2, mode: 'cycle', created_at: Time.utc(2026, 12, 3, 10))
    AiToolsAiActionCharge.create!(account_id: account.id, action: 'gap_faq_test', credits: 1, mode: 'cycle', created_at: Time.utc(2026, 12, 3, 10))
    AiToolsAiPlaygroundRun.create!(account_id: account.id, cost_usd: 0.01, llm_calls: 1, created_at: Time.utc(2026, 12, 3, 10))
    AiToolsAiLlmUsage.create!(account_id: account.id, role: 'chat', source: 'spoke_describe', cost_usd: 0.02, created_at: Time.utc(2026, 12, 3, 10))
    AiToolsAiUnansweredQuery.create!(account: account, question: 'q', question_normalized: 'q', reason: 'no_docs',
                                 fix_credits_charged: 1, analysed_at: Time.utc(2026, 12, 3, 10))

    summary = described_class.new(account, params).build[:summary]

    expect(summary).to include(
      gap_analysis_count: 1,
      gap_test_count: 1,
      playground_runs: 1,
      spoke_runs: 1,
      playground_credits_used: 2,
      gap_test_credits_used: 1
    )
    expect(summary).not_to have_key(:costs)
  end

  it 'summarizes credit activity and AI replies for the selected range' do
    AiToolsAiCreditTransaction.create!(account_id: account.id, delta: 10, balance_after: 10, reason: 'grant', created_at: Time.utc(2026, 12, 2, 10))
    AiToolsAiCreditTransaction.create!(account_id: account.id, delta: -1, balance_after: 9, reason: 'usage', created_at: Time.utc(2026, 12, 3, 10))
    AiToolsAiCreditTransaction.create!(account_id: account.id, delta: -2, balance_after: 7, reason: 'expiry', created_at: Time.utc(2026, 12, 4, 10))
    AiToolsAiUsagePeriod.create!(account_id: account.id, period_start: Time.utc(2026, 12, 1), period_end: Time.utc(2027, 1, 1), used: 1)
    AiToolsRagRun.connection.execute(
      AiToolsRagRun.sanitize_sql_array([
                                     "INSERT INTO ai_tools_chat_history (account_id, conversation_id, role, content, created_at) VALUES (:a, 1, 'assistant', 'hello', :t)",
                                     { a: account.id, t: Time.utc(2026, 12, 3, 11) }
                                   ])
    )
    AiToolsRagRun.connection.execute(
      AiToolsRagRun.sanitize_sql_array([
                                     "INSERT INTO ai_tools_chat_history (account_id, conversation_id, role, content, created_at) VALUES (:a, 2, 'assistant', 'hello', :t)",
                                     { a: account.id, t: Time.utc(2026, 12, 4, 11) }
                                   ])
    )

    result = described_class.new(account, params).build

    expect(result[:mode]).to eq('credit')
    expect(result[:summary]).to include(
      ai_replies: 2,
      credits_used: 1,
      credits_granted: 10,
      credits_expired: 2,
      credit_balance: 7
    )
    expect(result[:series]).to include(
      hash_including(date: '2026-12-03', replies: 1, credits_used: 1),
      hash_including(date: '2026-12-04', replies: 1, credits_expired: 2)
    )
    expect(result[:periods].first).to include(used: 1, period_end_date: '2026-12-31')
    expect(result[:transactions].length).to eq(3)
  end

  it 'returns periods active first with inclusive end dates' do
    config = AiToolsHubConfig.find_by!(account_id: account.id, name: 'package_limit')
    values = config.default_value.deep_dup
    values['value'].merge!('billing_period_start_on' => '2026-12-01', 'billing_period_end_on' => '2027-01-31')
    config.update!(value: values)
    active = AiToolsAiUsagePeriod.create!(account_id: account.id, period_start: Time.utc(2026, 12, 1),
                                          period_end: Time.utc(2027, 2, 1), used: 2, status: 'active')
    closed = AiToolsAiUsagePeriod.create!(account_id: account.id, period_start: Time.utc(2027, 2, 1),
                                          period_end: Time.utc(2027, 3, 1), used: 1, status: 'closed')
    params = { since: Time.utc(2026, 12, 1).to_i.to_s, until: Time.utc(2027, 3, 1).to_i.to_s,
               group_by: 'day', timezone_offset: '0' }

    periods = described_class.new(account, params).build[:periods]

    expect(periods.map { |period| period[:period_start] }).to eq([active.period_start.iso8601, closed.period_start.iso8601])
    expect(periods.first[:period_end_date]).to eq('2027-01-31')
  end
end
