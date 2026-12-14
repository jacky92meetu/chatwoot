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

  it 'reports progress after each OCR batch' do
    allow(described_class).to receive(:enabled?).and_return(true)
    allow(Ai::HubConfig).to receive(:load).and_return({})
    progress = []
    ocr = described_class.new(
      bytes: '%PDF-1.3', filename: 'scan.pdf', account_id: 1, max_text_bytes: 1024,
      on_progress: ->(done, total, stage) { progress << [done, total, stage] }
    )
    allow(ocr).to receive(:with_source).and_yield('scan.pdf')
    allow(ocr).to receive(:render_pages).and_return([{ page: 1, path: 'one.png' }, { page: 2, path: 'two.png' }])
    allow(ocr).to receive(:ocr_batch).and_return("[[PAGE:1]]\nfirst page\n[[PAGE:2]]\nsecond page")

    expect(ocr.extract_pages).to eq([
                                      { number: 1, text: 'first page' },
                                      { number: 2, text: 'second page' }
                                    ])
    expect(progress).to eq([[0, 2, 'ocr'], [2, 2, 'ocr']])
  end

  it 'does not attempt OCR when image understanding is disabled' do
    allow(Ai::RagImageSettings).to receive(:settings_for).with(1).and_return(
      'enabled' => false, 'mode' => 'vision'
    )

    expect(described_class.extract(bytes: '%PDF-1.3', filename: 'scan.pdf', account_id: 1,
                                   max_text_bytes: 1024)).to be_nil
  end
end
