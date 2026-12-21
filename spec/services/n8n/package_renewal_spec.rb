require 'rails_helper'

RSpec.describe N8n::PackageRenewal do
  let(:account) { create(:account) }
  let(:actor) { create(:super_admin) }
  let(:tenant) do
    N8nTenantRoute.create!(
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
    allow(N8n::AiQuota).to receive(:notify_status)
  end

  def configure_package(values)
    N8nHubConfig.create!(
      account_id: account.id,
      config_type: 'setting',
      name: 'package_limit',
      default_value: { 'name' => 'package_limit', 'type' => 'setting', 'value' => values }
    )
  end

  describe 'cycle mode' do
    before { configure_package('ai_quota_mode' => 'cycle', 'ai_replies_month' => 10) }

    it 'rejects a duplicate renewal inside the idempotency window' do
      described_class.new(account, actor: actor).perform

      expect do
        described_class.new(account, actor: actor).perform
      end.to raise_error(N8n::PackageRenewal::Error, /renewed recently/)
    end

    it 'resets AI and RAG usage without changing the cycle dates' do
      quota = N8n::AiQuota.status(account.id)
      period_start = Time.zone.parse(quota[:period_start])
      period_end = Time.zone.parse(quota[:period_end])
      period = N8nAiUsagePeriod.find_by(account_id: account.id, period_start: period_start)
      period.update!(used: 7)
      source = N8nRagSource.create!(
        account: account,
        name: 'main_site',
        default_value: { 'type' => 'rag_site', 'url' => 'https://example.com', 'enabled' => true },
        is_active: true
      )
      N8nRagEmbeddingBucket.create!(
        account_id: account.id, bucket_key: "cycle:#{period_start.iso8601}",
        period_start: period_start, tokens_used: 100_000, credits_charged: 1
      )
      run = N8nRagRun.create!(account: account, status: 'success', started_at: Time.current, finished_at: Time.current)
      N8nRagReindexUsage.create!(
        account_id: account.id,
        hub_config: source,
        source_key: 'https://example.com',
        run: run,
        mode: 'cycle',
        period_start: period_start
      )

      renewal = described_class.new(account, actor: actor).perform
      quota_after = N8n::AiQuota.status(account.id)
      rag_after = N8n::RagReindexQuota.status(account.id)

      expect(renewal).to have_attributes(mode: 'cycle', reason: 'cycle_reset')
      expect(renewal.ai_used_before).to eq(7)
      expect(renewal.rag_used_before).to eq(100_000)
      expect(quota_after[:used]).to eq(0)
      expect(rag_after[:tokens_used]).to eq(0)
      expect(Time.zone.parse(quota_after[:period_start])).to eq(period_start)
      expect(Time.zone.parse(quota_after[:period_end])).to eq(period_end)
    end

    it 'renews with an exact future cycle end date' do
      travel_to(Time.utc(2026, 12, 15, 12)) do
        renewal = described_class.new(account, actor: actor, renewal_date: '2027-01-10').perform
        quota_after = N8n::AiQuota.status(account.id)

        expect(renewal).to have_attributes(period_start: Time.utc(2026, 12, 10), period_end: Time.utc(2027, 1, 10))
        expect(quota_after[:period_start]).to eq('2026-12-10T00:00:00Z')
        expect(quota_after[:period_end]).to eq('2027-01-10T00:00:00Z')
        expect(N8n::Limits.setting_values(account.id)['billing_cycle_anchor_on']).to eq('2027-01-10')
      end
    end

    it 'rejects an invalid or past renewal date' do
      expect do
        described_class.new(account, actor: actor, renewal_date: 'not-a-date').perform
      end.to raise_error(N8n::PackageRenewal::Error, /valid date/)

      expect do
        described_class.new(account, actor: actor, renewal_date: 1.day.ago.to_date.iso8601).perform
      end.to raise_error(N8n::PackageRenewal::Error, /future/)
    end
  end

  describe 'credit mode' do
    before { configure_package('ai_quota_mode' => 'credit', 'credit_expiry_days' => 30) }

    it 'adds the last top-up amount to the available balance' do
      N8n::AiQuota.add_credits!(account.id, amount: 500, actor_id: actor.id, expires_in_days: 30)
      N8n::AiQuota.consume!(account.id, amount: 463)

      renewal = described_class.new(account, actor: actor).perform
      quota_after = N8n::AiQuota.status(account.id)

      expect(renewal).to have_attributes(mode: 'credit', reason: 'early_renewal_topup')
      expect(renewal.credits_before).to eq(37)
      expect(renewal.top_up_amount).to eq(500)
      expect(renewal.credits_after).to eq(537)
      expect(quota_after[:remaining]).to eq(537)
      expect(renewal.source_type).to eq('N8nAiCreditTransaction')
      expect(N8nAiCreditLot.where(account_id: account.id).order(:id).last.expires_at).to be_within(1.minute).of(30.days.from_now)
    end

    it 'restores the exact balance from the latest manual set' do
      N8n::AiQuota.set_credits!(account.id, target: 500, actor_id: actor.id)
      N8n::AiQuota.consume!(account.id, amount: 463)

      renewal = described_class.new(account, actor: actor).perform

      expect(renewal).to have_attributes(mode: 'credit', reason: 'reset_to_manual_target')
      expect(renewal.top_up_amount).to eq(500)
      expect(renewal.credits_after).to eq(500)
      expect(N8n::AiQuota.status(account.id)[:remaining]).to eq(500)
    end

    it 'sets the expiry of renewed credits to the exact renewal date' do
      N8n::AiQuota.add_credits!(account.id, amount: 500, actor_id: actor.id, expires_in_days: 30)
      N8n::AiQuota.consume!(account.id, amount: 463)
      renewal_date = 45.days.from_now.to_date.iso8601

      described_class.new(account, actor: actor, renewal_date: renewal_date).perform

      expected = ActiveSupport::TimeZone['UTC'].local(*renewal_date.split('-').map(&:to_i), 23, 59, 59)
      expect(N8nAiCreditLot.where(account_id: account.id).order(:id).last.expires_at).to eq(expected)
    end

    it 'sets the expiry on the manual-set renewal path too' do
      N8n::AiQuota.set_credits!(account.id, target: 500, actor_id: actor.id)
      N8n::AiQuota.consume!(account.id, amount: 463)
      renewal_date = 45.days.from_now.to_date.iso8601

      described_class.new(account, actor: actor, renewal_date: renewal_date).perform

      expected = ActiveSupport::TimeZone['UTC'].local(*renewal_date.split('-').map(&:to_i), 23, 59, 59)
      expect(N8nAiCreditLot.where(account_id: account.id).order(:id).last.expires_at).to eq(expected)
    end

    it 'raises when there is no previous top-up' do
      expect do
        described_class.new(account, actor: actor).perform
      end.to raise_error(N8n::PackageRenewal::Error, /No previous credit top-up/)
    end
  end
end
