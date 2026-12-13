require 'rails_helper'

RSpec.describe Ai::PdfOcr do
  it 'is enabled only when RAG image understanding uses vision' do
    allow(Ai::RagImageSettings).to receive(:settings_for).with(1).and_return(
      'enabled' => true, 'mode' => 'vision'
    )
    expect(described_class.enabled?(1)).to be(true)

    allow(Ai::RagImageSettings).to receive(:settings_for).with(1).and_return(
      'enabled' => true, 'mode' => 'off'
    )
    expect(described_class.enabled?(1)).to be(false)
  end

  it 'does not attempt OCR when image understanding is disabled' do
    allow(Ai::RagImageSettings).to receive(:settings_for).with(1).and_return(
      'enabled' => false, 'mode' => 'vision'
    )

    expect(described_class.extract(bytes: '%PDF-1.3', filename: 'scan.pdf', account_id: 1,
                                   max_text_bytes: 1024)).to be_nil
  end
end
