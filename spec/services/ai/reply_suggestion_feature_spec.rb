require 'rails_helper'

RSpec.describe Ai::ReplySuggestionFeature do
  let(:account) { create(:account) }

  it 'is on by default with no daily limit' do
    expect(described_class.agent_payload(account.id)).to include(available: true, reply_suggestion_max_per_day: 0)
  end

  it 'is unavailable when the super admin or the account admin switches it off' do
    described_class.update!(account.id, enabled: false)
    expect(described_class.active?(account.id)).to be(false)
    described_class.update!(account.id, enabled: true, account_enabled: false)
    expect(described_class.active?(account.id)).to be(false)
  end

  it 'is unavailable when AI is disabled for the account' do
    Ai::Availability.update!(account.id, enabled: false)

    expect(described_class.active?(account.id)).to be(false)
    expect(described_class.agent_payload(account.id)).to include(available: false, configured: true, ai_enabled: false)
    expect { described_class.check!(account.id) }
      .to raise_error(described_class::DisabledError, Ai::Availability::DISABLED_MESSAGE)
  end

  it 'blocks suggestions once the daily limit of chat calls is used' do
    described_class.update!(account.id, max_per_day: 1)
    AiToolsAiLlmUsage.create!(account_id: account.id, source: described_class::SOURCE, kind: 'embedding', model: 'm')
    expect { described_class.check!(account.id) }.not_to raise_error
    AiToolsAiLlmUsage.create!(account_id: account.id, source: described_class::SOURCE, kind: 'chat', model: 'm')
    expect { described_class.check!(account.id) }.to raise_error(described_class::InvalidError)
  end

  it 'rejects an invalid limit' do
    expect { described_class.update!(account.id, max_per_day: -1) }.to raise_error(described_class::InvalidError)
  end
end
