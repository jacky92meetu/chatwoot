require 'rails_helper'

RSpec.describe Ai::RateLimiter do
  let(:account_id) { 986_543 }
  let(:provider) { "test-#{SecureRandom.hex(4)}" }

  before do
    allow(Ai::RateLimitSettings).to receive(:for).with(account_id).and_return(
      'enabled' => true, 'requests_per_minute' => 1, 'max_concurrent' => 1
    )
  end

  it 'raises an Exceeded error when the per-minute limit is reached' do
    token = described_class.acquire!(account_id: account_id, provider: provider, model: 'm')
    expect { described_class.acquire!(account_id: account_id, provider: provider, model: 'm') }
      .to raise_error(described_class::Exceeded) do |error|
        expect(error.retry_after).to be > 0
      end
  ensure
    described_class.release(token)
  end

  it 'releases the concurrency slot' do
    token = described_class.acquire!(account_id: account_id, provider: provider, model: 'm')
    described_class.release(token)

    expect { described_class.acquire!(account_id: account_id, provider: provider, model: 'second') }.not_to raise_error
  end
end