# Extracts and indexes a local RAG upload on the dedicated AI queue. The web
# request only creates the upload record, so OCR/media processing cannot block it.
class Ai::RagFileProcessJob < ApplicationJob
  queue_as :ai_rag
  sidekiq_options timeout: 1800

  def perform(upload_id)
    upload = AiToolsRagUpload.find_by(id: upload_id)
    # No source means it was deleted while the upload was still queued.
    return unless upload&.source
    return if upload.account&.suspended?
    if skip_if_ai_disabled(upload.account_id)
      upload.update(status: 'failed', stage: 'failed', error: Ai::Availability::DISABLED_MESSAGE, finished_at: Time.current)
      return
    end

    AiTools::RagReindexQuota.ensure_available!(
      upload.account_id, message: 'Not enough AI credits to process this file. Please top up AI credits and try again.'
    )
    start!(upload)
    bytes = upload.raw_content.to_s.b
    raise 'The uploaded file data is missing.' if bytes.empty?

    pages = extract_pages(upload, bytes)
    save_file!(upload, page_text(upload, pages), bytes.bytesize)
    index!(upload, pages.length)
    complete!(upload, pages.length)
  rescue StandardError => e
    upload&.update(status: 'failed', stage: 'failed', error: e.message, finished_at: Time.current)
    raise
  end

  private

  def start!(upload)
    upload.update!(status: 'extracting', stage: 'extracting', progress: 5, total: 100,
                   started_at: Time.current, error: nil)
  end

  def extract_pages(upload, bytes)
    progress = lambda do |done, total, _stage|
      report_progress(upload, 5 + ((done.to_f / [total.to_i, 1].max) * 60), 'extracting')
    end
    Ai::DocumentTextExtractor.extract_pages(
      filename: upload.filename, content_type: upload.content_type.to_s, bytes: bytes,
      max_text_bytes: Ai::RagUploadSettings.settings_for(upload.account_id)['max_text_bytes'],
      account_id: upload.account_id, on_progress: progress
    )
  end

  def page_text(upload, pages)
    return pages.map { |page| "[[PAGE:#{page[:number]}]]\n#{page[:text]}" }.join("\n\n") if pdf?(upload)

    pages.map { |page| page.fetch(:text) }.join("\n\n")
  end

  def pdf?(upload)
    File.extname(upload.filename).downcase == '.pdf'
  end

  def index!(upload, page_count)
    upload.update!(status: 'indexing', stage: 'indexing', progress: 70, total: 100, pages: page_count)
    progress = lambda do |done, total, _stage|
      report_progress(upload, 70 + ((done.to_f / [total.to_i, 1].max) * 25), 'indexing')
    end
    Ai::RagIndexer.index_file(upload.account, upload.source, force: true, on_progress: progress)
  end

  def complete!(upload, page_count)
    upload.update!(status: 'success', stage: 'done', progress: 100, total: 100,
                   pages: page_count, chunks: chunk_count(upload),
                   finished_at: Time.current, raw_content: nil)
  end

  def report_progress(upload, percent, stage)
    upload.update!(progress: percent.to_i.clamp(0, 100), total: 100, stage: stage,
                   updated_at: Time.current)
  end

  def save_file!(upload, text, byte_size)
    file = upload.source.rag_file || upload.source.build_rag_file
    file.assign_attributes(account_id: upload.account_id, filename: upload.filename,
                           content_type: upload.content_type.presence,
                           byte_size: byte_size, content: text)
    file.save!
  end

  def chunk_count(upload)
    source = upload.source
    config = source.value.presence || source.default_value
    key = config['source_key'].presence || "file://#{source.id}"
    AiToolsRagUpload.connection.select_value(
      AiToolsRagUpload.sanitize_sql_array(
        ["SELECT count(*) FROM ai_tools_docs WHERE account_id = :a AND (metadata->>'site' = :key OR metadata->>'site' LIKE :prefix)",
         { a: upload.account_id, key: key, prefix: "#{key}#page=%" }]
      )
    ).to_i
  end
end
