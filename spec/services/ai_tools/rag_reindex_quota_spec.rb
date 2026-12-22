require 'rails_helper'

RSpec.describe AiTools::RagReindexQuota do
  let(:account) { create(:account) }
  let!(:source) do
    AiToolsRagSource.create!(
      account: account, name: 'main_site',
      default_value: { 'type' => 'rag_site', 'url' => 'https://example.com', 'enabled' => true },
      is_active: true
    )
  end
  let(:sources) { [{ hub_config_id: source.id, source_key: 'https://example.com' }] }
  let(:run) { AiToolsRagRun.create!(account: account, status: 'running', started_at: Time.current) }

  before do
    AiToolsTenantRoute.create!(
      account_id: account.id, chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token', agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000', is_active: true
    )
    allow(AiTools::AiQuota).to receive(:broadcast)
  end

  def create_limits(values)
    AiToolsHubConfig.create!(
      account_id: account.id, config_type: 'setting', name: 'package_limit',
      default_value: { 'name' => 'package_limit', 'type' => 'setting', 'value' => values }
    )
  end

  def usage
    described_class.ensure_usage_rows!(account.id, run, sources).first
  end

  describe 'tokens per credit set to 0' do
    before { create_limits('ai_quota_mode' => 'cycle', 'ai_replies_month' => 10, 'rag_reindex_tokens_per_credit' => 0) }

    it 'never charges and reports the account as free' do
      result = described_class.record_tokens!(account_id: account.id, tokens: 200_000, usage: usage)

      expect(result[:charged]).to eq(0)
      expect(described_class.status(account.id)).to include(free: true, tokens_per_credit: 0, tokens_used: 200_000, credits_used: 0)
    end
  end

  describe 'shared cycle bucket' do
    before do
      create_limits('ai_quota_mode' => 'cycle', 'ai_replies_month' => 10)
    end

    it 'does not charge until cumulative tokens reach the 50K default' do
      expect(described_class.record_tokens!(account_id: account.id, tokens: 49_999, usage: usage))
        .to include(ok: true, charged: 0)
      expect(described_class.status(account.id)).to include(
        tokens_used: 49_999, credits_used: 0, pending_tokens: 49_999, paused: false
      )

      expect(described_class.record_tokens!(account_id: account.id, tokens: 1, usage: usage))
        .to include(ok: true, charged: 1)
      expect(described_class.status(account.id)).to include(
        tokens_used: 50_000, credits_used: 1, pending_tokens: 0
      )
      expect(AiTools::AiQuota.status(account.id)[:used]).to eq(1)
    end

    it 'charges one additional block at 100K and resets only at cycle renewal' do
      described_class.record_tokens!(account_id: account.id, tokens: 50_000, usage: usage)
      described_class.record_tokens!(account_id: account.id, tokens: 50_000, usage: usage)

      expect(described_class.status(account.id)).to include(tokens_used: 100_000, credits_used: 2)
      expect(AiTools::AiQuota.status(account.id)[:used]).to eq(2)

      described_class.reset_cycle!(account.id)
      expect(described_class.status(account.id)).to include(tokens_used: 0, credits_used: 0)

      expect(described_class.record_tokens!(account_id: account.id, tokens: 50_000, usage: usage))
        .to include(ok: true, charged: 1)
    end
  end

  describe 'custom tokens per credit' do
    before do
      create_limits('ai_quota_mode' => 'cycle', 'ai_replies_month' => 10, 'rag_reindex_tokens_per_credit' => 30_000)
    end

    it 'charges and reports using the configured block size' do
      expect(described_class.record_tokens!(account_id: account.id, tokens: 29_999, usage: usage))
        .to include(ok: true, charged: 0)
      expect(described_class.record_tokens!(account_id: account.id, tokens: 1, usage: usage))
        .to include(ok: true, charged: 1)
      expect(described_class.status(account.id)).to include(
        tokens_per_credit: 30_000, default_tokens_per_credit: 50_000, credits_used: 1, pending_tokens: 0
      )
    end
  end

  describe 'shared credit bucket' do
    before do
      create_limits('ai_quota_mode' => 'credit')
      AiTools::AiQuota.add_credits!(account.id, amount: 5)
    end

    it 'charges one credit per completed 50K block' do
      described_class.record_tokens!(account_id: account.id, tokens: 50_000, usage: usage)

      expect(described_class.status(account.id)).to include(credits_used: 1, pending_tokens: 0)
      expect(AiTools::AiQuota.status(account.id)[:remaining]).to eq(4)
    end

    it 'keeps tokens pending when credits are unavailable and settles later' do
      AiTools::AiQuota.consume!(account.id, amount: 5)

      result = described_class.record_tokens!(account_id: account.id, tokens: 50_000, usage: usage)
      expect(result).to include(ok: false)
      expect(described_class.status(account.id)).to include(tokens_used: 50_000, paused: false)

      AiTools::AiQuota.add_credits!(account.id, amount: 1)
      expect(described_class.settle!(account.id)).to include(ok: true, charged: 1)
      expect(described_class.status(account.id)).to include(credits_used: 1)
    end
  end

  it 'records uploaded file tokens in the same bucket' do
    create_limits('ai_quota_mode' => 'credit')
    AiTools::AiQuota.add_credits!(account.id, amount: 1)
    file_usage = described_class.file_usage_for(account.id, source, 'file://example')

    described_class.record_tokens!(account_id: account.id, tokens: 50_000, usage: file_usage)

    expect(file_usage.reload).to have_attributes(input_tokens: 50_000, credits_charged: 1,
                                                 source_type: 'file')
    expect(described_class.status(account.id)[:credits_used]).to eq(1)
  end
end
