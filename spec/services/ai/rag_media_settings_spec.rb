require 'rails_helper'

RSpec.describe Ai::RagMediaSettings do
  let(:account) { create(:account) }

  before do
    AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                         default_value: { 'embeddingModel' => 'm1', 'chatModel' => 'm2', 'topK' => 4 })
  end

  it 'defaults video and audio to disabled' do
    expect(described_class.settings_for(account.id)).to include(
      'video_enabled' => false, 'audio_enabled' => false,
      'max_media_per_page' => 3, 'max_media_bytes' => 26_214_400
    )
  end

  it 'persists media toggles and limits under rag_engine.media' do
    described_class.update!(account.id, 'video_enabled' => true, 'audio_enabled' => 'true',
                                        'max_media_per_page' => 2, 'max_media_bytes' => 1_048_576)

    expect(described_class.settings_for(account.id)).to include(
      'video_enabled' => true, 'audio_enabled' => true,
      'max_media_per_page' => 2, 'max_media_bytes' => 1_048_576
    )
  end

  it 'rejects invalid limits' do
    expect { described_class.update!(account.id, 'max_media_per_page' => 0) }
      .to raise_error(described_class::InvalidError, /max_media_per_page/)
    expect { described_class.update!(account.id, 'max_media_bytes' => 1) }
      .to raise_error(described_class::InvalidError, /max_media_bytes/)
  end
end
