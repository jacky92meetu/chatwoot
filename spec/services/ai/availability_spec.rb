require 'rails_helper'

RSpec.describe Ai::Availability do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }

  it 'is enabled by default' do
    expect(described_class.enabled?(account.id)).to be(true)
    expect(described_class.disabled?(account.id)).to be(false)
  end

  it 'stores the flag per account and raises while disabled' do
    expect(described_class.update!(account.id, enabled: false)).to be(false)
    expect(described_class.disabled?(other_account.id)).to be(false)
    expect { described_class.ensure!(account.id) }
      .to raise_error(described_class::DisabledError, described_class::DISABLED_MESSAGE)

    expect(described_class.update!(account.id, enabled: true)).to be(true)
    expect(described_class.ensure!(account.id)).to be(true)
  end
end
