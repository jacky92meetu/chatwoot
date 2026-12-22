require 'rails_helper'

RSpec.describe Ai::AssistantSettings do
  let(:account) { create(:account) }

  it 'updates the AI showname and global system prompt without changing the bot switch' do
    AiToolsHubConfig.create!(account: account, config_type: 'setting', name: 'aiBotEnabled',
                         default_value: { 'name' => 'aiBotEnabled', 'type' => 'setting', 'value' => true, 'showName' => '' })

    described_class.update!(account.id, show_name: 'Melorita', global_system_prompt: 'Be kind.')

    expect(described_class.payload(account.id)).to include(
      show_name: 'Melorita', global_system_prompt: 'Be kind.'
    )
    setting = AiToolsHubConfig.find_by!(account_id: account.id, config_type: 'setting', name: 'aiBotEnabled')
    expect(setting.value['value']).to be(true)
    prompt = AiToolsHubConfig.find_by!(account_id: account.id, config_type: 'instruction', name: 'global_system_prompt')
    expect(prompt.value['text']).to eq('Be kind.')
  end

  it 'rejects a blank global prompt' do
    expect { described_class.update!(account.id, show_name: 'AI', global_system_prompt: ' ') }
      .to raise_error(described_class::InvalidError, /blank/)
  end
end
