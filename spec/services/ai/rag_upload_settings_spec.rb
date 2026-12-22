require 'rails_helper'

RSpec.describe Ai::RagUploadSettings do
  let(:account) { create(:account) }

  before do
    AiToolsHubConfig.create!(account: account, config_type: 'rag_engine', name: 'rag_engine',
                         default_value: { 'engine' => 'ai_tools', 'embeddingModel' => 'openai/text-embedding-3-small',
                                           'chatModel' => 'openai/gpt-4o-mini', 'topK' => 4 })
  end

  it 'defaults to 10 MB uploads and 2 MB extracted text' do
    expect(described_class.settings_for(account.id)).to eq(
      'max_file_bytes' => 10.megabytes, 'max_text_bytes' => 2.megabytes
    )
  end

  it 'coerces stored values and keeps the default for blanks' do
    row = AiToolsHubConfig.find_by!(account_id: account.id, config_type: 'rag_engine')
    row.update!(value: (row.value.presence || row.default_value).to_h.merge(
      'local_upload' => { 'max_file_bytes' => '15728640', 'max_text_bytes' => nil }
    ))

    expect(described_class.settings_for(account.id)).to eq(
      'max_file_bytes' => 15.megabytes, 'max_text_bytes' => 2.megabytes
    )
  end

  it 'persists validated limits under rag_engine.local_upload' do
    described_class.update!(account.id, 'max_file_bytes' => '15728640', 'max_text_bytes' => '3145728')

    expect(described_class.settings_for(account.id)).to eq(
      'max_file_bytes' => 15.megabytes, 'max_text_bytes' => 3.megabytes
    )
    row = AiToolsHubConfig.find_by!(account_id: account.id, config_type: 'rag_engine')
    expect(row.value.dig('local_upload', 'max_file_bytes')).to eq(15.megabytes)
  end

  it 'rejects invalid values' do
    expect { described_class.update!(account.id, 'max_file_bytes' => '0') }
      .to raise_error(described_class::InvalidError, /max_file_bytes/)
    expect { described_class.update!(account.id, 'max_text_bytes' => '999999999') }
      .to raise_error(described_class::InvalidError, /max_text_bytes/)
    expect { described_class.update!(account.id, {}) }
      .to raise_error(described_class::InvalidError, /No local upload settings/)
  end

  it 'requires a RAG engine configuration when writing' do
    other = create(:account)

    expect { described_class.update!(other.id, 'max_file_bytes' => 1.megabyte) }
      .to raise_error(described_class::InvalidError, /RAG engine/)
  end
end
