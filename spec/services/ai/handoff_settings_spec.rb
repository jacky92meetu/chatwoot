require 'rails_helper'

RSpec.describe Ai::HandoffSettings do
  let(:account) { create(:account) }

  it 'is off when the account has no handoffEnabled setting' do
    AiToolsHubConfig.where(account_id: account.id, name: 'handoffEnabled').delete_all

    expect(described_class.ai_only?(account.id)).to be(false)
  end

  it 'stores AI-only mode as handoffEnabled=false and can turn it off again' do
    expect(described_class.update!(account.id, true)).to eq(ai_only_mode: true)
    expect(AiToolsHubConfig.find_by(account_id: account.id, name: 'handoffEnabled').value['value']).to be(false)

    expect(described_class.update!(account.id, false)).to eq(ai_only_mode: false)
  end
end
