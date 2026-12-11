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
end
