require 'rails_helper'

RSpec.describe Ai::PackageLimitSettings do
  let(:account) { create(:account) }

  it 'stores and validates the billing cycle day and timezone' do
    result = described_class.update!(account.id, 'billing_cycle_day' => 15, 'billing_timezone' => 'Asia/Kuala_Lumpur')

    expect(result[:values]).to include('billing_cycle_day' => 15, 'billing_timezone' => 'Asia/Kuala_Lumpur')
    expect(result[:billing_timezones]).to include('UTC', 'Asia/Kuala_Lumpur')
    expect(described_class.update!(account.id, 'billing_cycle_day' => '' , 'billing_timezone' => '')[:values])
      .not_to include('billing_cycle_day', 'billing_timezone')
  end

  it 'preserves the renewal anchor unless cycle settings change' do
    Ai::HubSettingStore.write_value!(account.id, AiTools::Limits::SETTING_NAME,
                                     { 'billing_cycle_day' => 5, 'billing_timezone' => 'UTC',
                                       'billing_cycle_anchor_on' => '2027-01-10' })

    unchanged = described_class.update!(account.id, 'billing_cycle_day' => 5, 'billing_timezone' => 'UTC')
    expect(unchanged[:values]['billing_cycle_anchor_on']).to eq('2027-01-10')

    changed = described_class.update!(account.id, 'billing_cycle_day' => 6)
    expect(changed[:values]).not_to include('billing_cycle_anchor_on')
  end

  it 'sets the exact cycle reset date and existing credit expiry' do
    date = 40.days.from_now.to_date.iso8601
    result = described_class.update!(account.id, 'billing_cycle_day' => 5, 'billing_timezone' => 'UTC',
                                                'billing_cycle_anchor_on' => date)
    expect(result[:values]['billing_cycle_anchor_on']).to eq(date)

    AiTools::AiQuota.add_credits!(account.id, amount: 10)
    result = described_class.update!(account.id, 'billing_timezone' => 'UTC', 'credit_expires_on' => date)
    expected = ActiveSupport::TimeZone['UTC'].local(*date.split('-').map(&:to_i), 23, 59, 59)
    expect(result[:credit_expires_on]).to eq(date)
    expect(AiToolsAiCreditLot.where(account_id: account.id).pick(:expires_at)).to eq(expected)
  end

  it 'rejects invalid or past exact dates' do
    expect { described_class.update!(account.id, 'billing_cycle_anchor_on' => 'not-a-date') }
      .to raise_error(described_class::InvalidError, /valid date/)
    expect { described_class.update!(account.id, 'credit_expires_on' => 1.day.ago.to_date.iso8601) }
      .to raise_error(described_class::InvalidError, /future/)
  end

  it 'rejects an invalid cycle day or timezone' do
    expect { described_class.update!(account.id, 'billing_cycle_day' => 29) }
      .to raise_error(described_class::InvalidError, /1 to 28/)
    expect { described_class.update!(account.id, 'billing_timezone' => 'Not/AZone') }
      .to raise_error(described_class::InvalidError, /valid timezone/)
  end

  it 'stores an explicit inclusive billing period and derives the next cycle anchor' do
    travel_to(Time.utc(2026, 12, 23, 12)) do
      cycle = AiToolsAiUsagePeriod.create!(account_id: account.id, period_start: Time.utc(2026, 12, 1),
                                           period_end: Time.utc(2027, 1, 1), status: 'active')
      result = described_class.update!(account.id, 'billing_period_start_on' => '2026-12-01',
                                                  'billing_period_end_on' => '2027-01-31')
      expect(result[:values]).to include('billing_period_start_on' => '2026-12-01',
                                         'billing_period_end_on' => '2027-01-31',
                                         'billing_cycle_anchor_on' => '2027-02-01')
      expect(AiTools::AiQuota.period_range(account.id).map { |t| t.utc.iso8601 }).to eq(%w[2026-12-01T00:00:00Z 2027-02-01T00:00:00Z])
      expect(cycle.reload).to have_attributes(period_start: Time.utc(2026, 12, 1),
                                              period_end: Time.utc(2027, 2, 1), status: 'active')
      expect { described_class.update!(account.id, 'billing_period_start_on' => '2026-12-01',
                                                   'billing_period_end_on' => '2027-01-31') }.not_to raise_error
      renewals = AiToolsAiPackageRenewal.where(account_id: account.id, reason: 'period_changed')
      expect(renewals.count).to eq(1)
      expect(renewals.first.cycle_id).to eq(cycle.id)
    end
  end

  it 'rolls to the next anchored period after the explicit period ends' do
    travel_to(Time.utc(2026, 12, 23, 12)) do
      described_class.update!(account.id, 'billing_period_start_on' => '2026-12-01',
                                          'billing_period_end_on' => '2027-01-31')
    end

    travel_to(Time.utc(2027, 2, 1, 12)) do
      period = AiTools::AiQuota.period_range(account.id)
      expect(period.map { |t| t.utc.iso8601 }).to eq(%w[2027-02-01T00:00:00Z 2027-03-01T00:00:00Z])
      cycle = described_class.update!(account.id, 'billing_timezone' => 'UTC')
      expect(cycle[:values]).to include('billing_period_end_on' => '2027-01-31')
      expect(AiToolsAiUsagePeriod.find_by(account_id: account.id, period_start: Time.utc(2027, 2, 1))&.period_label)
        .to be_present
    end
  end

  it 'rejects an explicit billing period that does not include today' do
    travel_to(Time.utc(2026, 12, 23, 12)) do
      expect do
        described_class.update!(account.id, 'billing_period_start_on' => '2027-01-01',
                                            'billing_period_end_on' => '2027-01-31')
      end.to raise_error(described_class::InvalidError, /include today/)
    end
  end
end
