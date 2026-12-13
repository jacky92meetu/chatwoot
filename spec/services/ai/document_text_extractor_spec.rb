require 'rails_helper'

RSpec.describe Ai::DocumentTextExtractor do
  it 'enforces a custom extracted text limit' do
    expect do
      described_class.extract(filename: 'a.txt', content_type: 'text/plain', bytes: 'x' * 2048,
                              max_text_bytes: 1024)
    end.to raise_error(described_class::Error, /too large/)
  end

  it 'uses vision OCR when a PDF has no text layer' do
    status = instance_double(Process::Status, success?: true)
    allow(Open3).to receive(:capture3).and_return(['', '', status])
    allow(Ai::PdfOcr).to receive(:extract_pages).and_return([{ number: 1, text: 'PETOPIA scanned text' }])

    pages = described_class.extract_pages(filename: 'PETOPIA GUIDE.pdf', content_type: 'application/pdf',
                                         bytes: '%PDF-1.3', max_text_bytes: 1024, account_id: 1)

    expect(pages).to eq([{ number: 1, text: 'PETOPIA scanned text' }])
    expect(Ai::PdfOcr).to have_received(:extract_pages).with(bytes: '%PDF-1.3', filename: 'PETOPIA GUIDE.pdf',
                                                             account_id: 1, max_text_bytes: 1024)
  end

  it 'returns a clear error when a scanned PDF cannot be read' do
    status = instance_double(Process::Status, success?: true)
    allow(Open3).to receive(:capture3).and_return(['', '', status])
    allow(Ai::PdfOcr).to receive(:extract_pages).and_return(nil)

    expect do
      described_class.extract(filename: 'scan.pdf', content_type: 'application/pdf',
                              bytes: '%PDF-1.3', max_text_bytes: 1024, account_id: 1)
    end.to raise_error(described_class::Error, /scanned\/image-only PDF/)
  end
end
