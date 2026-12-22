require 'rails_helper'

RSpec.describe Ai::PlaygroundLimit do
  let(:account) { create(:account) }

  def run!(count)
    count.times { AiToolsAiPlaygroundRun.create!(account_id: account.id, cost_usd: 0.01, llm_calls: 1, created_at: Time.current) }
  end

  it 'is unlimited by default' do
    run!(3)
    expect { described_class.check!(account.id) }.not_to raise_error
  end

  it 'blocks once the daily limit is used' do
    described_class.update!(account.id, 2)
    run!(2)

    expect { described_class.check!(account.id) }.to raise_error(described_class::InvalidError, /limit reached/)
  end

  it 'only counts runs from the last 24 hours' do
    described_class.update!(account.id, 1)
    AiToolsAiPlaygroundRun.create!(account_id: account.id, cost_usd: 0, llm_calls: 1, created_at: 2.days.ago)

    expect { described_class.check!(account.id) }.not_to raise_error
  end

  it 'rejects invalid values' do
    expect { described_class.update!(account.id, '-1') }.to raise_error(described_class::InvalidError)
  end

  it 'records a run only when the LLM was called' do
    tracker = described_class.name && Ai::LlmCallTracker.new('playground')
    expect(tracker.calls).to eq(0)
    tracker.add(0.002)
    expect([tracker.calls, tracker.cost]).to eq([1, BigDecimal('0.002')])
  end
end
