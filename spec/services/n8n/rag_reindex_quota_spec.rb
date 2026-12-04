require 'rails_helper'

RSpec.describe N8n::RagReindexQuota do
  let(:account) { create(:account) }
  let!(:source) do
    N8nHubConfig.create!(
      account: account,
      config_type: 'rag_site',
      name: 'main_site',
      default_value: { 'type' => 'rag_site', 'url' => 'https://example.com', 'enabled' => true },
      is_active: true
    )
  end
  let!(:second_source) do
    N8nHubConfig.create!(
      account: account,
      config_type: 'rag_site',
      name: 'second_site',
      default_value: { 'type' => 'rag_site', 'url' => 'https://example.org', 'enabled' => true },
      is_active: true
    )
  end
  let(:sources) { [{ hub_config_id: source.id, source_key: 'https://example.com' }] }

  before do
    N8nTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
    allow(N8n::AiQuota).to receive(:broadcast)
  end

  def create_limits(values)
    N8nHubConfig.create!(
      account_id: account.id,
      config_type: 'setting',
      name: 'package_limit',
      default_value: { 'name' => 'package_limit', 'type' => 'setting', 'value' => values }
    )
  end

  def create_run
    N8nRagRun.create!(
      account: account,
      status: 'success',
      started_at: Time.current,
      finished_at: Time.current
    )
  end

  describe 'cycle mode' do
    it 'limits total attempts across sources, not attempts per source' do
      create_limits('rag_reindex_attempts' => 2)
      first_run = create_run
      second_run = create_run

      described_class.consume_for_run!(account_id: account.id, run: first_run, sources: sources)
      described_class.consume_for_run!(account_id: account.id, run: second_run, sources: sources)

      expect(described_class.status(account.id)).to include(
        mode: 'cycle', used: 2, limit: 2, remaining: 0, unlimited: false
      )
      expect do
        described_class.consume_for_run!(account_id: account.id, run: create_run, sources: sources)
      end.to raise_error(N8n::Limits::LimitError, /attempt limit exceeded/)
    end

    it 'allows unlimited attempts when the field is empty' do
      2.times do
        described_class.consume_for_run!(account_id: account.id, run: create_run, sources: sources)
      end

      expect(described_class.status(account.id)).to include(
        mode: 'cycle', unlimited: true, remaining: nil
      )
    end

    it 'counts every source in one run against the total' do
      create_limits('rag_reindex_attempts' => 2)
      both_sources = [
        sources.first,
        { hub_config_id: second_source.id, source_key: 'https://example.org' }
      ]

      described_class.consume_for_run!(account_id: account.id, run: create_run, sources: both_sources)

      expect(described_class.status(account.id)).to include(used: 2, limit: 2, remaining: 0)
    end
  end

  describe 'credit mode' do
    before do
      create_limits('ai_quota_mode' => 'credit', 'rag_reindex_attempts' => 2)
      N8n::AiQuota.add_credits!(account.id, amount: 5)
    end

    it 'deducts the configured credit cost per source attempt' do
      run = create_run

      described_class.consume_for_run!(account_id: account.id, run: run, sources: sources)

      expect(N8nRagReindexUsage.last).to have_attributes(
        credits_charged: 2, mode: 'credit', run_id: run.id
      )
      expect(N8n::AiQuota.status(account.id)[:remaining]).to eq(3)
      expect(N8nAiCreditTransaction.where(account_id: account.id, reason: 'rag_reindex').count).to eq(1)
    end

    it 'does not double-charge when the same run is retried' do
      run = create_run

      2.times do
        described_class.consume_for_run!(account_id: account.id, run: run, sources: sources)
      end

      expect(N8nRagReindexUsage.where(account_id: account.id, run_id: run.id).count).to eq(1)
      expect(N8n::AiQuota.status(account.id)[:remaining]).to eq(3)
    end

    it 'rejects the run before creating usage when credits are insufficient' do
      N8nAiCreditAccount.find_by(account_id: account.id).update!(balance: 1)
      N8nAiCreditLot.where(account_id: account.id).find_each { |lot| lot.update!(remaining: 0) }

      expect do
        described_class.consume_for_run!(account_id: account.id, run: create_run, sources: sources)
      end.to raise_error(N8n::Limits::LimitError, /Not enough AI credits/)

      expect(N8nRagReindexUsage.where(account_id: account.id).count).to eq(0)
    end
  end
end
