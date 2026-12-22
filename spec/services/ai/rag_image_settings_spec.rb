require 'rails_helper'

RSpec.describe Ai::RagImageSettings do
  let(:account) { create(:account) }

  before do
    AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                         default_value: { 'engine' => 'ai_tools', 'embeddingModel' => 'openai/text-embedding-3-small',
                                           'chatModel' => 'openai/gpt-4o-mini', 'topK' => 4 })
  end

  it 'uses qwen as the default vision model' do
    expect(described_class::DEFAULT_MODEL).to eq('qwen/qwen3.7-flash')
  end

  it 'defaults to enabled vision mode' do
    settings = described_class.settings_for(account.id)

    expect(settings).to include('enabled' => true, 'mode' => 'vision')
    expect(settings).not_to have_key('model')
    expect(settings).not_to have_key('ocr_fallback')
    expect(described_class.enabled?(account.id)).to be(true)
  end

  it 'persists validated settings back into the rag_engine config' do
    described_class.update!(account.id, 'enabled' => 'false', 'mode' => 'alt',
                                        'max_images_per_page' => '3', 'max_image_bytes' => '100000')

    expect(described_class.settings_for(account.id)).to include(
      'enabled' => false, 'mode' => 'alt', 'max_images_per_page' => 3, 'max_image_bytes' => 100_000
    )
  end

  it 'rejects OCR and unknown modes' do
    expect { described_class.update!(account.id, 'mode' => 'ocr') }
      .to raise_error(described_class::InvalidError, /mode/)
    expect { described_class.update!(account.id, 'mode' => 'nope') }
      .to raise_error(described_class::InvalidError, /mode/)
  end

  it 'uses the AI model providers vision model, falling back to the default' do
    expect(described_class.model_for(account.id)).to eq(described_class::DEFAULT_MODEL)

    Ai::ModelProviders.update!(account.id, roles: { 'vision' => { 'model' => 'anthropic/claude-haiku-5.5' } })

    expect(described_class.model_for(account.id)).to eq('anthropic/claude-haiku-5.5')
  end

  it 'clamps image limits to their valid ranges' do
    expect { described_class.update!(account.id, 'max_images_per_page' => '0') }
      .to raise_error(described_class::InvalidError, /max_images_per_page/)
    expect { described_class.update!(account.id, 'max_image_bytes' => '99999999') }
      .to raise_error(described_class::InvalidError, /max_image_bytes/)
  end
end
