require 'rails_helper'

RSpec.describe Ai::GapFaqEntryIndexJob do
  let(:account) { create(:account) }
  let(:config) { { 'type' => 'rag_site', 'source_type' => 'file', 'enabled' => true, 'source_key' => 'file://gap' } }
  let!(:source) do
    AiToolsRagSource.create!(account_id: account.id, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME,
                         default_value: config, value: config, is_active: true)
  end
  let(:entry) do
    AiToolsAiGapFaqEntry.create!(account_id: account.id, question: 'Q', answer: 'A')
  end

  it 'indexes the entry under its source key' do
    allow(Ai::RagIndexer).to receive(:index_entry)

    described_class.perform_now(entry.id)

    expect(Ai::RagIndexer).to have_received(:index_entry).with(
      account, source, "#{config['source_key']}#page=#{entry.id}", entry.indexed_text
    )
  end
end
