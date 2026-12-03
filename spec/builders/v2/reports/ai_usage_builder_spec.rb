require 'rails_helper'

RSpec.describe V2::Reports::AiUsageBuilder do
  let(:account) { create(:account) }
  let(:since_time) { Time.utc(2026, 12, 1, 0) }
  let(:until_time) { Time.utc(2026, 12, 10, 23) }
  let(:params) do
    { since: since_time.to_i.to_s, until: until_time.to_i.to_s, group_by: 'day', timezone_offset: '0' }
  end

  before do
    N8nTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
    N8nHubConfig.create!(
      account_id: account.id,
      config_type: 'setting',
      name: 'package_limit',
      default_value: { 'name' => 'package_limit', 'type' => 'setting', 'value' => { 'ai_quota_mode' => 'credit', 'credit_expiry_days' => 30 } }
    )
    N8nAiCreditAccount.create!(account_id: account.id, balance: 7)
  end

  it 'summarizes credit activity and AI replies for the selected range' do
    N8nAiCreditTransaction.create!(account_id: account.id, delta: 10, balance_after: 10, reason: 'grant', created_at: Time.utc(2026, 12, 2, 10))
    N8nAiCreditTransaction.create!(account_id: account.id, delta: -1, balance_after: 9, reason: 'usage', created_at: Time.utc(2026, 12, 3, 10))
    N8nAiCreditTransaction.create!(account_id: account.id, delta: -2, balance_after: 7, reason: 'expiry', created_at: Time.utc(2026, 12, 4, 10))
    N8nAiUsagePeriod.create!(account_id: account.id, period_start: Time.utc(2026, 12, 1), period_end: Time.utc(2027, 1, 1), used: 1)
    N8nRagRun.connection.execute(
      N8nRagRun.sanitize_sql_array([
                                     "INSERT INTO n8n_chat_history (account_id, conversation_id, role, content, created_at) VALUES (:a, 1, 'assistant', 'hello', :t)",
                                     { a: account.id, t: Time.utc(2026, 12, 3, 11) }
                                   ])
    )
    N8nRagRun.connection.execute(
      N8nRagRun.sanitize_sql_array([
                                     "INSERT INTO n8n_chat_history (account_id, conversation_id, role, content, created_at) VALUES (:a, 2, 'assistant', 'hello', :t)",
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
    expect(result[:periods].first).to include(used: 1)
    expect(result[:transactions].length).to eq(3)
  end
end
