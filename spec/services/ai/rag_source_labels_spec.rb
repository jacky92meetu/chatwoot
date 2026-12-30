require 'rails_helper'

RSpec.describe Ai::RagSourceLabels do
  let(:account) { create(:account) }

  before do
    AiToolsRagSource.create!(
      account: account, name: 'Help Center', is_active: true,
      default_value: { 'source_type' => 'website', 'url' => 'https://example.com/help' },
      value: { 'source_type' => 'website', 'url' => 'https://example.com/help' }
    )
    AiToolsRagSource.create!(
      account: account, name: 'Product Guide', is_active: true,
      default_value: { 'source_type' => 'file', 'source_key' => 'file://abc-123' },
      value: { 'source_type' => 'file', 'source_key' => 'file://abc-123' }
    )
  end

  it 'resolves page URLs and file chunk keys to source name and type' do
    labels = described_class.new(account.id).labels_for(
      ['https://example.com/help/returns', 'file://abc-123#page=2', 'file://abc-123#page=3']
    )

    expect(labels).to eq(['Help Center (Website)', 'Product Guide (Local text file)'])
  end

  it 'does not expose unknown file keys and falls back to readable types' do
    labels = described_class.new(account.id).labels_for(['file://missing#page=1', 'https://unknown.test/page'])

    expect(labels).to eq(['Local text file', 'Website'])
  end
end
