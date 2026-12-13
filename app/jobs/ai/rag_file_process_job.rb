# Extracts and indexes a local RAG upload on the dedicated AI queue. The web
# request only creates the upload record, so OCR/media processing cannot block it.
class Ai::RagFileProcessJob < ApplicationJob
  queue_as :ai_rag
  sidekiq_options timeout: 1800

  def perform(upload_id)
    upload = N8nRagUpload.find_by(id: upload_id)
    return unless upload
    return if upload.account&.suspended?

    upload.update!(status: 'extracting', stage: 'extracting', progress: 0, total: 1,
                   started_at: Time.current, error: nil)
    bytes = upload.raw_content.to_s.b
    raise 'The uploaded file data is missing.' if bytes.empty?

    pages = Ai::DocumentTextExtractor.extract_pages(
      filename: upload.filename, content_type: upload.content_type.to_s, bytes: bytes,
      max_text_bytes: Ai::RagUploadSettings.settings_for(upload.account_id)['max_text_bytes'],
      account_id: upload.account_id
    )
    text = if File.extname(upload.filename).downcase == '.pdf'
             pages.map { |page| "[[PAGE:#{page[:number]}]]\n#{page[:text]}" }.join("\n\n")
           else
             pages.map { |page| page[:text] }.join("\n\n")
           end
    save_file!(upload, text, bytes.bytesize)
    upload.update!(status: 'indexing', stage: 'indexing', progress: 1, total: [pages.length, 1].max,
                   pages: pages.length)
    Ai::RagIndexer.index_file(upload.account, upload.source, force: true)
    upload.update!(status: 'success', stage: 'done', progress: [pages.length, 1].max,
                   total: [pages.length, 1].max, pages: pages.length,
                   chunks: chunk_count(upload), finished_at: Time.current, raw_content: nil)
  rescue StandardError => e
    upload&.update(status: 'failed', stage: 'failed', error: e.message, finished_at: Time.current)
    raise
  end

  private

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
    N8nRagUpload.connection.select_value(
      N8nRagUpload.sanitize_sql_array(
        ["SELECT count(*) FROM n8n_docs WHERE account_id = :a AND (metadata->>'site' = :key OR metadata->>'site' LIKE :prefix)",
         { a: upload.account_id, key: key, prefix: "#{key}#page=%" }]
      )
    ).to_i
  end
end
