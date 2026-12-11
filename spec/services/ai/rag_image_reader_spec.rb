require 'rails_helper'

RSpec.describe Ai::RagImageReader do
  let(:account) { create(:account) }
  let(:cfg) { { settings: {} } }

  def reader(settings)
    described_class.new(cfg: cfg, account_id: account.id, settings: settings)
  end

  it 'returns nothing when image reading is disabled' do
    result = reader('enabled' => false, 'mode' => 'vision').describe(url: 'https://example.com/a.png', alt: 'Logo')

    expect(result).to be_nil
  end

  it 'returns alt text in alt mode without fetching the image' do
    result = reader('enabled' => true, 'mode' => 'alt', 'include_alt_text' => true)
             .describe(url: 'https://example.com/a.png', alt: 'Our logo')

    expect(result).to eq('Our logo')
  end

  it 'rejects private hosts without making a network request' do
    result = reader('enabled' => true, 'mode' => 'vision', 'model' => 'deepseek/deepseek-v4.1-flash-1017')
             .describe(url: 'http://localhost:3000/a.png', alt: nil)

    expect(result).to be_nil
  end
end
