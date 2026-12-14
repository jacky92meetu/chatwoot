require 'rails_helper'

RSpec.describe Ai::GapSettings do
  let(:account) { create(:account) }

  it 'defaults to no auto-fix and no charge' do
    settings = described_class.for(account.id)

    expect(settings).to include('autoFix' => false, 'approveChargeCredits' => 0, 'deepResearch' => false)
    expect(settings).not_to have_key('hybridSearch')
    expect(described_class.charge_credits(settings)).to eq(0)
  end

  it 'persists sanitized values and treats a blank charge as free' do
    described_class.update!(account.id, 'autoFix' => 'true', 'approveChargeCredits' => '3', 'maxAnalysesPerDay' => 50000)

    expect(described_class.for(account.id)).to include('autoFix' => true, 'approveChargeCredits' => 3, 'maxAnalysesPerDay' => 10_000)

    described_class.update!(account.id, 'approveChargeCredits' => '')
    expect(described_class.charge_credits(described_class.for(account.id))).to eq(0)
  end
end
