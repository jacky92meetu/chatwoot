require 'rails_helper'

RSpec.describe Ai::RagFileProcessJob do
  let(:account) { create(:account) }
  let(:source) do
    AiToolsRagSource.create!(account: account, name: 'Uploaded guide',
                         default_value: { 'type' => 'rag_site', 'source_type' => 'file',
                                          'source_key' => 'file://guide', 'enabled' => true })
  end

  before do
    allow(Ai::DocumentTextExtractor).to receive(:extract_pages)
      .and_return([{ number: 1, text: 'uploaded text' }])
    allow(Ai::RagIndexer).to receive(:index_file).and_return(true)
  end

  it 'extracts, stores and indexes the uploaded content' do
    upload = AiToolsRagUpload.create!(account: account, source: source, filename: 'guide.txt',
                                  content_type: 'text/plain', byte_size: 5, raw_content: 'hello',
                                  status: 'queued', stage: 'queued')

    described_class.perform_now(upload.id)
    upload.reload

    expect(upload.status).to eq('success')
    expect(upload.stage).to eq('done')
    expect(source.reload.rag_file.content).to eq('uploaded text')
  end

  it 'reports extraction and indexing progress' do
    upload = AiToolsRagUpload.create!(account: account, source: source, filename: 'guide.txt',
                                  content_type: 'text/plain', byte_size: 5, raw_content: 'hello',
                                  status: 'queued', stage: 'queued')
    observed = []
    allow(Ai::DocumentTextExtractor).to receive(:extract_pages) do |**args|
      args[:on_progress].call(1, 2, 'ocr')
      [{ number: 1, text: 'uploaded text' }]
    end
    allow(Ai::RagIndexer).to receive(:index_file) do |_account, _source, force:, on_progress:|
      observed << upload.reload.progress
      on_progress.call(1, 1, 'indexing')
      force
    end

    described_class.perform_now(upload.id)

    expect(observed).to eq([70])
    expect(upload.reload.progress_percent).to eq(100)
  end

  it 'records extraction failures' do
    allow(Ai::DocumentTextExtractor).to receive(:extract_pages).and_raise(Ai::DocumentTextExtractor::Error, 'bad PDF')
    upload = AiToolsRagUpload.create!(account: account, source: source, filename: 'guide.pdf',
                                  content_type: 'application/pdf', byte_size: 5, raw_content: 'hello',
                                  status: 'queued', stage: 'queued')

    expect { described_class.perform_now(upload.id) }.to raise_error(Ai::DocumentTextExtractor::Error)
    expect(upload.reload.status).to eq('failed')
    expect(upload.error).to eq('bad PDF')
  end
end
