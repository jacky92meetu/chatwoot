require 'rails_helper'

RSpec.describe Ai::PackageSettings do
  let(:account) { create(:account) }

  before do
    N8nHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                         default_value: { 'engine' => 'n8n', 'embeddingModel' => 'openai/text-embedding-3-small',
                                           'chatModel' => 'openai/gpt-4o-mini', 'topK' => 4 })
  end

  it 'exposes the RAG image understanding fields' do
    expect(described_class.fields.keys).to include(
      'image_enabled', 'image_mode', 'image_include_alt_text', 'image_max_images_per_page',
      'image_max_image_bytes', 'image_min_image_bytes', 'image_prompt'
    )
  end

  it 'reads and writes RAG image settings through the shared service' do
    expect(described_class.read(account.id, 'image_enabled')).to be(true)
    expect(described_class.read(account.id, 'image_mode')).to eq('vision')

    described_class.write(account.id, 'image_enabled', false)
    described_class.write(account.id, 'image_mode', 'alt')
    described_class.write(account.id, 'image_max_images_per_page', 3)

    expect(Ai::RagImageSettings.settings_for(account.id)).to include(
      'enabled' => false, 'mode' => 'alt', 'max_images_per_page' => 3
    )
  end

  it 'exposes the account limit fields' do
    expect(described_class.fields.keys).to include(
      'account_agents_limit', 'account_inboxes_limit'
    )
  end

  it 'writes positive account limits and preserves other limits' do
    account.update!(limits: { 'agents' => 5, 'inboxes' => 2, 'emails' => 100 })
    expect(described_class.read(account.id, 'account_agents_limit')).to eq(5)
    expect(described_class.read(account.id, 'account_inboxes_limit')).to eq(2)

    described_class.write(account.id, 'account_agents_limit', 12)
    described_class.write(account.id, 'account_inboxes_limit', 4)

    expect(account.reload.limits).to include(
      'agents' => 12, 'inboxes' => 4, 'emails' => 100
    )
  end

  it 'leaves account limits unchanged when the package value is zero' do
    account.update!(limits: { 'agents' => 5, 'inboxes' => 2 })

    described_class.write(account.id, 'account_agents_limit', 0)
    described_class.write(account.id, 'account_inboxes_limit', 0)

    expect(account.reload.limits).to eq('agents' => 5, 'inboxes' => 2)
  end
end
