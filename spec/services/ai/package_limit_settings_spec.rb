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
end
