require 'rails_helper'

RSpec.describe AiTools::AiQuota do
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
    allow(described_class).to receive(:broadcast)
  end

  def create_limits(values)
    AiToolsHubConfig.create!(
      account_id: account.id,
      config_type: 'setting',
      name: 'package_limit',
      default_value: { 'name' => 'package_limit', 'type' => 'setting', 'value' => values }
    )
  end

  describe 'cycle mode (default)' do
    it 'is the default when no package_limit is configured and is unlimited' do
      status = described_class.status(account.id)

      expect(status[:mode]).to eq('cycle')
      expect(status[:unlimited]).to be(true)
      expect(status[:remaining]).to be_nil
      expect(described_class.consume!(account.id)).to include(ok: true, unlimited: true)
    end

    it 'consumes replies against the period counter and blocks at the limit' do
      create_limits('ai_replies_month' => 2)

      expect(described_class.consume!(account.id)[:ok]).to be(true)
      expect(described_class.consume!(account.id)[:remaining]).to eq(0)

      blocked = described_class.consume!(account.id)

      expect(blocked[:ok]).to be(false)
      expect(described_class.status(account.id)).to include(used: 2, remaining: 0, exhausted: true)
    end

    it 'consumes multiple AI reply units atomically in cycle mode' do
      create_limits('ai_replies_month' => 5)

      expect(described_class.consume!(account.id, amount: 3)).to include(ok: true, used: 3, remaining: 2)
      expect(described_class.consume!(account.id, amount: 3)).to include(ok: false)
      expect(described_class.status(account.id)).to include(used: 3, remaining: 2)
    end

    it 'is idempotent per source reference in cycle mode' do
      create_limits('ai_replies_month' => 5)
      reference = { type: 'message', id: 123 }

      expect(described_class.consume!(account.id, reference: reference)).to include(ok: true, used: 1)
      expect(described_class.consume!(account.id, reference: reference)).to include(ok: true, used: 1, idempotent: true)
      expect(described_class.status(account.id)).to include(used: 1)
    end

    it 'recalculates cycle used from authoritative reply and other charges' do
      create_limits('ai_replies_month' => 100)
      now = Time.current
      AiToolsRagRun.connection.execute(
        ActiveRecord::Base.sanitize_sql_array([
                                                  'INSERT INTO ai_tools_chat_history (account_id, conversation_id, role, content, created_at) ' \
                                                  "VALUES (:a, 1, 'assistant', 'hello', :t)",
                                                  { a: account.id, t: now }
                                                ])
      )
      AiToolsAiUnansweredQuery.create!(account: account, question: 'q', question_normalized: 'q', reason: 'no_docs',
                                   fix_credits_charged: 2, analysed_at: now)
      AiToolsAiActionCharge.create!(account_id: account.id, action: 'playground', credits: 3, mode: 'cycle', created_at: now)

      expect(described_class.recalculate_cycle_used!(account.id)).to eq(6)
      expect(described_class.status(account.id)).to include(used: 6, remaining: 94)
    end

    it 'uses the configured billing cycle day and timezone' do
      create_limits('ai_replies_month' => 10, 'billing_cycle_day' => 20, 'billing_timezone' => 'UTC')

      travel_to(Time.utc(2026, 12, 15, 12)) do
        status = described_class.status(account.id)
        expect(status[:period_start]).to eq('2026-11-20T00:00:00Z')
        expect(status[:period_end]).to eq('2026-12-20T00:00:00Z')
      end

      travel_to(Time.utc(2026, 12, 25, 12)) do
        expect(described_class.status(account.id)[:period_start]).to eq('2026-12-20T00:00:00Z')
      end
    end

    it 'uses a billing cycle anchor date when present' do
      create_limits('ai_replies_month' => 10, 'billing_timezone' => 'UTC', 'billing_cycle_anchor_on' => '2027-01-10')

      travel_to(Time.utc(2026, 12, 15, 12)) do
        status = described_class.status(account.id)
        expect(status[:period_start]).to eq('2026-12-10T00:00:00Z')
        expect(status[:period_end]).to eq('2027-01-10T00:00:00Z')
      end

      travel_to(Time.utc(2027, 2, 11, 12)) do
        status = described_class.status(account.id)
        expect(status[:period_start]).to eq('2027-02-10T00:00:00Z')
        expect(status[:period_end]).to eq('2027-03-10T00:00:00Z')
      end
    end
  end

  describe 'credit mode' do
    before { create_limits('ai_quota_mode' => 'credit', 'credit_expiry_days' => 30) }

    it 'reports the balance and expiry after a top-up' do
      described_class.add_credits!(account.id, amount: 3)

      expect(described_class.status(account.id)).to include(
        mode: 'credit', remaining: 3, unlimited: false, exhausted: false
      )
      expect(described_class.status(account.id)[:expires_at]).to be_present
    end

    it 'uses an explicit expires_at for a top-up lot' do
      expiry = Time.utc(2027, 2, 1, 23, 59, 59)
      described_class.add_credits!(account.id, amount: 3, expires_at: expiry)

      expect(AiToolsAiCreditLot.find_by(account_id: account.id).expires_at).to eq(expiry)
    end

    it 'consumes one credit per reply and is idempotent per reference' do
      described_class.add_credits!(account.id, amount: 2)
      reference = { type: 'message', id: 42 }

      expect(described_class.available?(account.id)).to be(true)
      expect(described_class.consume!(account.id, reference: reference)).to include(ok: true, remaining: 1)
      expect(described_class.consume!(account.id, reference: reference)).to include(ok: true, remaining: 1, idempotent: true)
      expect(described_class.consume!(account.id, reference: { type: 'message', id: 43 })).to include(ok: true, remaining: 0)

      blocked = described_class.consume!(account.id, reference: { type: 'message', id: 44 })
      expect(blocked[:ok]).to be(false)
      expect(described_class.available?(account.id)).to be(false)
      expect(described_class.status(account.id)[:exhausted]).to be(true)
    end

    it 'consumes multiple credits from multiple lots in one charge' do
      described_class.add_credits!(account.id, amount: 1)
      described_class.add_credits!(account.id, amount: 1)
      reference = { type: 'rag_reindex_usage', id: 7 }

      result = described_class.consume!(account.id, reference: reference, amount: 2, reason: 'rag_reindex')

      expect(result).to include(ok: true, remaining: 0)
      expect(AiToolsAiCreditLot.where(account_id: account.id).sum(:remaining)).to eq(0)
      expect(AiToolsAiCreditTransaction.find_by(account_id: account.id, reference_type: 'rag_reindex_usage',
                                            reference_id: 7)).to have_attributes(delta: -2, reason: 'rag_reindex')
    end

    it 'clamps the balance at zero and expires lots' do
      described_class.add_credits!(account.id, amount: 1, expires_in_days: 1)
      AiToolsAiCreditLot.find_by(account_id: account.id).update!(expires_at: 1.day.ago)

      expect(described_class.expire_account!(account.id)).to eq(1)
      expect(described_class.status(account.id)[:remaining]).to eq(0)
      expect(AiToolsAiCreditTransaction.where(account_id: account.id, reason: 'expiry').count).to eq(1)
    end
  end

  describe '#exhausted_message' do
    it 'uses the dedicated creditExhausted message in credit mode' do
      create_limits('ai_quota_mode' => 'credit')
      AiToolsHubConfig.create!(
        account_id: account.id,
        config_type: 'message',
        name: 'creditExhausted',
        default_value: { 'name' => 'creditExhausted', 'type' => 'message',
                         'fallback' => 'No credits left, please contact the team.' }
      )

      expect(described_class.exhausted_message(account.id, 'hello')).to eq('No credits left, please contact the team.')
    end
  end

  describe 'manual credit adjustments' do
    before { create_limits('ai_quota_mode' => 'credit') }

    it 'allows a negative balance and offsets debt before creating a new lot' do
      described_class.add_credits!(account.id, amount: 10)
      described_class.set_credits!(account.id, target: -5)

      expect(described_class.status(account.id)).to include(remaining: -5, debt: 5, exhausted: true)
      expect(AiToolsAiCreditLot.where(account_id: account.id).sum(:remaining)).to eq(0)

      described_class.add_credits!(account.id, amount: 12)

      expect(described_class.status(account.id)[:remaining]).to eq(7)
      expect(AiToolsAiCreditLot.where(account_id: account.id).sum(:remaining)).to eq(7)
      expect(AiToolsAiCreditTransaction.where(account_id: account.id, reason: 'manual_set').last.target_balance).to eq(-5)
    end

    it 'sets an exact balance and records a target even when unchanged' do
      described_class.set_credits!(account.id, target: 25)
      expect(described_class.status(account.id)[:remaining]).to eq(25)

      described_class.set_credits!(account.id, target: 25)
      expect(AiToolsAiCreditTransaction.where(account_id: account.id, reason: 'manual_set').last)
        .to have_attributes(delta: 0, balance_after: 25, target_balance: 25)
    end

    it 'does not erase negative debt when expiring lots' do
      described_class.set_credits!(account.id, target: -3)
      expect(described_class.expire_account!(account.id)).to eq(0)
      expect(described_class.status(account.id)[:remaining]).to eq(-3)
    end
  end

  it 'is disabled when the account has no active tenant route' do
    AiToolsTenantRoute.find_by(account_id: account.id).update!(is_active: false)

    expect(described_class.status(account.id)).to include(enabled: false)
  end

  describe 'explicit billing period' do
    it 'uses explicit dates and rolls a future anchor back to the current monthly cycle' do
      create_limits('ai_replies_month' => 10, 'billing_timezone' => 'UTC',
                    'billing_period_start_on' => '2026-12-01', 'billing_period_end_on' => '2027-01-31',
                    'billing_cycle_anchor_on' => '2027-02-01')
      travel_to(Time.utc(2026, 12, 23, 12)) do
        expect(described_class.status(account.id)).to include(period_start: '2026-12-01T00:00:00Z',
                                                               period_end: '2027-02-01T00:00:00Z')
      end
      travel_to(Time.utc(2027, 2, 10, 12)) do
        expect(described_class.status(account.id)).to include(period_start: '2027-02-01T00:00:00Z',
                                                               period_end: '2027-03-01T00:00:00Z')
      end
    end
  end
end
