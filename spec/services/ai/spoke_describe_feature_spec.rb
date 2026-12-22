require 'rails_helper'

RSpec.describe Ai::SpokeDescribeFeature do
  let(:account) { create(:account) }

  def use!(count, at: Time.current)
    count.times { AiToolsAiLlmUsage.create!(account_id: account.id, role: 'gap', source: described_class::SOURCE, cost_usd: 0.001, created_at: at) }
  end

  it 'is enabled and unlimited by default' do
    use!(3)
    expect(described_class.enabled?(account.id)).to be(true)
    expect { described_class.check!(account.id) }.not_to raise_error
  end

  it 'refuses when switched off' do
    described_class.update!(account.id, enabled: false)
    expect { described_class.check!(account.id) }.to raise_error(described_class::DisabledError)
  end

  it 'blocks at the daily limit but only counts the last 24 hours' do
    described_class.update!(account.id, max_per_day: 2)
    use!(1, at: 2.days.ago)
    use!(1)
    expect { described_class.check!(account.id) }.not_to raise_error
    use!(1)
    expect { described_class.check!(account.id) }.to raise_error(described_class::InvalidError, /limit reached/)
  end

  it 'rejects invalid limits' do
    expect { described_class.update!(account.id, max_per_day: '-1') }.to raise_error(described_class::InvalidError)
  end
end
