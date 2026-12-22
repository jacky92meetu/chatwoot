require 'rails_helper'

RSpec.describe V2::Reports::AiUsageBuilder do
  let(:account) { create(:account) }
  let(:since_time) { Time.utc(2026, 12, 1) }
  let(:until_time) { Time.utc(2026, 12, 31) }
  let(:params) do
    { since: since_time.to_i.to_s, until: until_time.to_i.to_s, group_by: 'day', timezone_offset: '0' }
  end
  let!(:source) do
    AiToolsRagSource.create!(
      account: account,
      name: 'main_site',
      default_value: { 'type' => 'rag_site', 'url' => 'https://example.com', 'enabled' => true },
      is_active: true
    )
  end
  let!(:run) { AiToolsRagRun.create!(account: account, status: 'success', started_at: Time.current, finished_at: Time.current) }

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
      default_value: {
        'name' => 'package_limit',
        'type' => 'setting',
        'value' => { 'ai_quota_mode' => 'cycle', 'ai_replies_month' => 10, 'rag_reindex_tokens_per_credit' => 100_000 }
      }
    )
  end

  it 'includes RAG cycle usage in the summary, series, and periods' do
    period_start = Time.zone.parse(AiTools::AiQuota.status(account.id)[:period_start])
    period = AiToolsAiUsagePeriod.find_or_initialize_by(account_id: account.id, period_start: period_start)
    period.update!(period_end: period_start + 1.month, used: 2)
    AiToolsRagEmbeddingBucket.create!(
      account_id: account.id, bucket_key: "cycle:#{period_start.iso8601}",
      period_start: period_start, tokens_used: 100_000, credits_charged: 1
    )
    AiToolsRagReindexUsage.create!(
      account_id: account.id,
      hub_config: source,
      source_key: 'https://example.com',
      run: run,
      mode: 'cycle',
      period_start: period_start,
      input_tokens: 100_000,
      created_at: since_time + 2.days
    )

    result = described_class.new(account, params).build

    expect(result[:summary]).to include(
      rag_reindex_used: 1,
      rag_reindex_tokens_used: 100_000,
      rag_reindex_limit: nil,
      rag_reindex_remaining: nil,
      rag_tokens_per_credit: 100_000
    )
    expect(result[:series]).to include(
      hash_including(date: '2026-12-03', rag_reindex_tokens: 100_000)
    )
    expect(result[:periods].first).to include(
      rag_reindex_used: 100_000,
      rag_reindex_limit: nil,
      rag_reindex_remaining: nil
    )
  end
end
