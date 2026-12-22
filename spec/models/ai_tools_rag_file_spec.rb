require 'rails_helper'

RSpec.describe AiToolsRagFile do
  let(:account) { create(:account) }
  let(:source) do
    AiToolsRagSource.create!(account: account, name: 'upload', is_active: true,
                         default_value: { 'source_type' => 'file', 'source_key' => 'file://test' })
  end

  before do
    AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                         default_value: { 'engine' => 'ai_tools', 'embeddingModel' => 'openai/text-embedding-3-small',
                                           'chatModel' => 'openai/gpt-4o-mini', 'topK' => 4 })
  end

  it 'accepts files within the account upload limit' do
    file = described_class.new(account: account, hub_config: source, filename: 'a.txt',
                               content: 'hello', byte_size: 5)

    expect(file).to be_valid
  end

  it 'rejects files above the configured maximum file size' do
    Ai::RagUploadSettings.update!(account.id, 'max_file_bytes' => 1.kilobyte)
    file = described_class.new(account: account, hub_config: source, filename: 'a.txt',
                               content: 'hello', byte_size: 2.kilobytes)

    expect(file).not_to be_valid
    expect(file.errors[:byte_size].join).to match(/smaller/)
  end

  it 'rejects extracted text above the configured maximum text size' do
    Ai::RagUploadSettings.update!(account.id, 'max_text_bytes' => 1.kilobyte)
    file = described_class.new(account: account, hub_config: source, filename: 'a.txt',
                               content: 'x' * 2.kilobytes, byte_size: 2.kilobytes)

    expect(file).not_to be_valid
    expect(file.errors[:content].join).to match(/smaller/)
  end
end
