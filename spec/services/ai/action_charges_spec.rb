require 'rails_helper'

RSpec.describe Ai::ActionCharges do
  let(:account) { create(:account) }

  it 'defaults every action charge to zero' do
    expect(described_class.charges_for(account.id)).to eq(described_class::DEFAULTS)
    expect(described_class.amount_for(account.id, 'gap_suggest')).to eq(0)
  end

  it 'stores configured charges and rejects invalid values' do
    described_class.update!(account.id, 'spoke_describe' => 2, 'gap_suggest' => 3)

    expect(described_class.charges_for(account.id)).to include('spoke_describe' => 2, 'gap_suggest' => 3)
    expect { described_class.update!(account.id, 'gap_suggest' => -1) }
      .to raise_error(described_class::InvalidError)
    expect { described_class.update!(account.id, 'gap_suggest' => 1001) }
      .to raise_error(described_class::InvalidError)
  end

  it 'charges configured credits through the quota and skips free or disabled accounts' do
    allow(AiTools::AiQuota).to receive(:active?).and_return(true)
    allow(AiTools::AiQuota).to receive(:consume!).and_return({ ok: true, mode: 'cycle' })
    described_class.update!(account.id, 'spoke_describe' => 2)

    expect(described_class.charge!(account.id, 'spoke_describe')).to eq(2)
    expect(AiToolsAiActionCharge.last).to have_attributes(account_id: account.id, action: 'spoke_describe', credits: 2, mode: 'cycle')
    expect(AiTools::AiQuota).to have_received(:consume!)
      .with(account.id, hash_including(amount: 2, reason: 'ai_action_charge'))
    expect(described_class.charge!(account.id, 'gap_suggest')).to eq(0)

    allow(AiTools::AiQuota).to receive(:active?).and_return(false)
    expect(described_class.charge!(account.id, 'spoke_describe')).to eq(0)
  end

  it 'consumes credits for every run, even when runs share the same reference' do
    allow(AiTools::AiQuota).to receive(:enabled?).and_return(true)
    described_class.update!(account.id, 'reply_suggestion' => 1)

    2.times { described_class.charge!(account.id, 'reply_suggestion', reference: { type: 'Conversation', id: 7 }) }

    expect(AiTools::AiQuota.cycle_used_for(account.id)).to eq(2)
    expect(AiToolsAiActionCharge.where(account_id: account.id).pluck(:reference_id)).to eq([7, 7])
  end

  it 'raises before the action when credits are insufficient' do
    allow(AiTools::AiQuota).to receive(:active?).and_return(true)
    allow(AiTools::AiQuota).to receive(:status).and_return(unlimited: false, remaining: 1)
    described_class.update!(account.id, 'gap_suggest' => 2)

    expect { described_class.ensure_credits!(account.id, 'gap_suggest') }
      .to raise_error(described_class::InsufficientCreditsError, /2 required/)
  end

  it 'requires available credits even when the configured action charge is zero' do
    allow(AiTools::AiQuota).to receive(:active?).and_return(true)
    allow(AiTools::AiQuota).to receive(:status).and_return(unlimited: false, remaining: 0)

    expect { described_class.ensure_credits!(account.id, 'playground') }
      .to raise_error(described_class::InsufficientCreditsError, /Not enough AI credits/)
  end
end
