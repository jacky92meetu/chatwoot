require 'rails_helper'

RSpec.describe AiTools::BillingCycle do
  let(:account) { create(:account) }
  let(:period) { [Time.utc(2026, 12, 1), Time.utc(2027, 2, 1)] }

  it 'updates the active row and folds overlapping legacy cycle rows into it' do
    active = AiToolsAiUsagePeriod.create!(account_id: account.id, period_start: period[0],
                                          period_end: Time.utc(2027, 1, 1), used: 5, status: 'active')
    legacy = AiToolsAiUsagePeriod.create!(account_id: account.id, period_start: Time.utc(2027, 1, 1),
                                          period_end: period[1], used: 9, status: 'closed')
    AiToolsAiActionCharge.create!(account_id: account.id, action: 'playground', credits: 2, mode: 'cycle',
                                  cycle_id: legacy.id, created_at: Time.utc(2027, 1, 2))

    synced = described_class.sync!(account.id, period: period)

    expect(synced.id).to eq(active.id)
    expect(synced.reload).to have_attributes(period_start: period[0], period_end: period[1], status: 'active', used: 5)
    expect(AiToolsAiUsagePeriod.exists?(legacy.id)).to be(false)
    expect(AiToolsAiActionCharge.where(account_id: account.id).pluck(:cycle_id)).to eq([active.id])
  end

  it 'does not touch another account cycles' do
    other = create(:account)
    other_cycle = AiToolsAiUsagePeriod.create!(account_id: other.id, period_start: Time.utc(2026, 12, 1),
                                               period_end: Time.utc(2027, 1, 1), status: 'active')

    described_class.sync!(account.id, period: period)

    expect(other_cycle.reload).to have_attributes(period_start: Time.utc(2026, 12, 1),
                                                  period_end: Time.utc(2027, 1, 1), status: 'active')
  end
end
