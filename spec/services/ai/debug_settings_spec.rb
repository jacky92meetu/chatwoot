require 'rails_helper'

RSpec.describe Ai::DebugSettings do
  let(:account) { create(:account) }

  it 'defaults to disabled when the setting is missing' do
    expect(described_class.payload(account.id)).to eq(is_debug: false)
  end

  it 'reads and updates the is_debug setting' do
    AiToolsHubConfig.create!(account: account, config_type: 'setting', name: 'is_debug',
                         default_value: { 'name' => 'is_debug', 'type' => 'setting', 'value' => true })

    expect(described_class.enabled?(account.id)).to be(true)

    described_class.update!(account.id, enabled: false)
    expect(described_class.enabled?(account.id)).to be(false)
    expect(AiToolsHubConfig.find_by!(account_id: account.id, config_type: 'setting',
                                 name: 'is_debug').value['value']).to be(false)

    described_class.update!(account.id, enabled: 'true')
    expect(described_class.enabled?(account.id)).to be(true)
  end
end
