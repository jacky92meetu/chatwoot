require 'rails_helper'

RSpec.describe AiTools::PackageMonitor do
  let(:account) { create(:account) }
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

  before { tenant }

  def configure_package(values)
    AiToolsHubConfig.create!(
      account_id: account.id,
      config_type: 'setting',
      name: 'package_limit',
      default_value: { 'name' => 'package_limit', 'type' => 'setting', 'value' => values }
    )
  end

  it 'reports an AI limit alert once the cycle limit is reached' do
    configure_package('ai_quota_mode' => 'cycle', 'ai_replies_month' => 1)
    AiTools::AiQuota.consume!(account.id)

    row = described_class.new(Account.where(id: account.id)).rows.first

    expect(row.mode).to eq('cycle')
    expect(row.alert_codes).to include(:ai_limit_reached)
    expect(row.renewable?).to be(true)
  end

  it 'reports low credit and computes the projected renewal balance' do
    configure_package('ai_quota_mode' => 'credit', 'credit_expiry_days' => 30)
    AiTools::AiQuota.add_credits!(account.id, amount: 5, expires_in_days: 30)

    row = described_class.new(Account.where(id: account.id)).rows.first

    expect(row.mode).to eq('credit')
    expect(row.alert_codes).to include(:credit_low)
    expect(row.credit_top_up_amount).to eq(5)
    expect(row.credit_renewal_balance).to eq(10)
    expect(row.renewable?).to be(true)
  end

  it 'uses a manual set as the renewal target' do
    configure_package('ai_quota_mode' => 'credit')
    AiTools::AiQuota.set_credits!(account.id, target: 500)

    row = described_class.new(Account.where(id: account.id)).rows.first

    expect(row.credit_manual_target).to eq(500)
    expect(row.credit_renewal_mode).to eq('set')
    expect(row.credit_renewal_balance).to eq(500)
    expect(row.renewable?).to be(true)
  end

  it 'reports suspended accounts' do
    account.update!(status: :suspended)

    row = described_class.new(Account.where(id: account.id)).rows.first

    expect(row.alert_codes).to include(:suspended)
  end
end
