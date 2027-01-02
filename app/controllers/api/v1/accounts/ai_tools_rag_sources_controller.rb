require 'base64'

class Api::V1::Accounts::AiToolsRagSourcesController < Api::V1::Accounts::AiToolsSettingsController
  include AiAvailabilityGuard
  before_action :ensure_ai_enabled!, only: %i[create update]
  MAX_SOURCES = 10
  EDITABLE_TEXT_BYTES = 200_000
  SOURCE_TYPES = AiToolsRagSource::SOURCE_TYPES

  def index
    @file_metadata = AiToolsRagFile.where(hub_config_id: record_scope.select(:id))
                               .select(:hub_config_id, :filename, :content_type, :byte_size, :updated_at)
                               .index_by(&:hub_config_id)
    @editable_text = editable_text_files
    render json: record_scope.order(:name).map { |record| serialize(record) }
  end

  def upload_limits
    render json: Ai::RagUploadSettings.payload(Current.account.id)
  end

  def create
    files = requested_files
    return create_multiple(files) if files.any?

    AiTools::Limits.check!(Current.account.id, 'rag_sources')
    return render json: { error: "You can add up to #{MAX_SOURCES} sources." }, status: :unprocessable_entity if record_scope.count >= MAX_SOURCES

    @record = nil
    content_uploaded = false
    AiToolsRagSource.transaction do
      @record = record_scope.create!(build_attributes(nil))
      content_uploaded = save_file_content!(@record)
    end
    Ai::RagFileProcessJob.perform_later(content_uploaded.id) if content_uploaded.is_a?(AiToolsRagUpload)
    Ai::RagFileIndexJob.perform_later(Current.account.id, @record.id) if content_uploaded == true
    render_record(status: content_uploaded.is_a?(AiToolsRagUpload) ? :accepted : :created)
  rescue AiTools::Limits::LimitError => e
    render json: { error: e.message }, status: :unprocessable_entity
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  def create_multiple(files)
    raw = params.require(:ai_tools_rag_source).to_unsafe_h.with_indifferent_access
    return render json: { error: 'Multiple file upload is only supported for local file sources.' }, status: :unprocessable_entity unless raw[:source_type].to_s == 'file'

    if record_scope.count + files.length > MAX_SOURCES
      return render json: { error: "You can add up to #{MAX_SOURCES} sources." }, status: :unprocessable_entity
    end

    jobs = []
    created = []
    uploads = []
    AiToolsRagSource.transaction do
      files.each do |file|
        AiTools::Limits.check!(Current.account.id, 'rag_sources')
        filename = File.basename(file[:filename].to_s.tr('\\', '/').presence || 'uploaded.txt')
        name = files.length == 1 ? raw[:name].to_s.strip.presence : nil
        name ||= unused_source_name(File.basename(filename, File.extname(filename)).presence || filename)
        attrs = build_attributes(nil, raw_override: raw.except('files').merge('name' => name))
        record = record_scope.create!(attrs)
        result = save_uploaded_file!(record, file_data: file[:file_data].to_s, plain_text: '', filename: filename,
                                            content_type: file[:content_type].to_s)
        created << record
        if result.is_a?(AiToolsRagUpload)
          uploads << result
          jobs << [Ai::RagFileProcessJob, result.id]
        elsif result == true
          jobs << [Ai::RagFileIndexJob, Current.account.id, record.id]
        end
      end
    end
    jobs.each do |job, *args|
      job == Ai::RagFileIndexJob ? job.perform_later(*args) : job.perform_later(args.first)
    end
    render json: { sources: created.map { |record| serialize(record) }, uploads: uploads.map { |upload| upload_json(upload) } },
           status: (uploads.any? ? :accepted : :created)
  rescue AiTools::Limits::LimitError => e
    render json: { error: e.message }, status: :unprocessable_entity
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  def update
    keys = params.require(:ai_tools_rag_source).keys
    return toggle_enabled if keys == %w[enabled]
    return toggle_reindex if keys == %w[reindex_enabled]

    old_config = @record.value.presence || @record.default_value
    old_type = source_type(old_config)
    old_key = source_key(@record)
    content_uploaded = false
    AiToolsRagSource.transaction do
      @record.update!(build_attributes(@record))
      content_uploaded = save_file_content!(@record)
    end
    new_type = source_type(@record.value.presence || @record.default_value)
    Ai::RagIndexer.cleanup_file(Current.account.id, old_key) if old_type == 'file' && new_type != 'file'
    Ai::RagFileProcessJob.perform_later(content_uploaded.id) if content_uploaded.is_a?(AiToolsRagUpload)
    Ai::RagFileIndexJob.perform_later(Current.account.id, @record.id) if content_uploaded == true
    render_record(status: content_uploaded.is_a?(AiToolsRagUpload) ? :accepted : :ok)
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  def destroy
    config = @record.value.presence || @record.default_value
    key = source_key(@record)
    file_source = source_type(config) == 'file'
    @record.destroy!
    Ai::RagIndexer.cleanup_file(Current.account.id, key) if file_source
    head :no_content
  end

  private

  def settings_model
    AiToolsRagSource
  end

  def render_record(status: :ok)
    payload = serialize(@record)
    payload[:upload] = upload_json(@upload) if @upload
    render json: payload, status: status
  end

  def upload_json(upload)
    {
      id: upload.id, status: upload.status, stage: upload.stage,
      progress: upload.progress, total: upload.total, percent: upload.progress_percent,
      pages: upload.pages, chunks: upload.chunks, error: upload.error,
      filename: upload.filename, created_at: upload.created_at, finished_at: upload.finished_at
    }
  end

  def serialize(record)
    config = record.value.presence || record.default_value
    file = @file_metadata ? @file_metadata[record.id] : record.rag_file
    editable = @editable_text&.dig(record.id)
    {
      id: record.id, name: record.name, source_type: source_type(config),
      url: config['url'], filename: file&.filename, content_type: file&.content_type,
      byte_size: file&.byte_size, has_content: file.present?,
      enabled: config['enabled'] != false, exclude: Array(config['exclude']),
      reindex_enabled: config['reindex_enabled'] != false,
      max_pages: config['maxPages'], selector: config['selector'].to_s,
      pages: page_counts.fetch(record.id, 0), updated_at: record.updated_at,
      indexed_at: file&.updated_at,
      virtual_source: record.name == Ai::GapFaqWriter::ENTRY_SOURCE_NAME
    }.merge(editable ? { content: editable.content, editable_text: true } : {})
  end

  # Small text/markdown files can be edited in place, for example the approved knowledge gap FAQ.
  def editable_text_files
    AiToolsRagFile.where(hub_config_id: record_scope.select(:id)).where(byte_size: ..EDITABLE_TEXT_BYTES)
              .where("filename ~* '\\.(md|markdown|txt)$'")
              .select(:hub_config_id, :content).index_by(&:hub_config_id)
  end

  def source_type(config)
    type = config['source_type'].to_s
    SOURCE_TYPES.include?(type) ? type : 'website'
  end

  # Pages indexed by the most recent successful run, matched back to each source.
  # Sources that run did not touch report zero.
  def page_counts
    @page_counts ||= begin
      sites = latest_indexed_sites
      record_scope.each_with_object({}) do |record, counts|
        config = record.value.presence || record.default_value
        counts[record.id] = if source_type(config) == 'file'
                              file_page_count(record)
                            else
                              sites[normalize_url(source_key(record))].to_i
                            end
      end
    end
  end

  def file_page_count(record)
    key = source_key(record)
    sql = 'SELECT count(*) FROM ai_tools_rag_pages WHERE account_id = :a AND (url = :key OR url LIKE :prefix)'
    AiToolsRagRun.connection.select_value(
      AiToolsRagRun.sanitize_sql_array([sql, { a: Current.account.id, key: key, prefix: "#{key}#page=%" }])
    ).to_i
  end

  # Flips only the enabled flag, leaving the source config and any uploaded file untouched.
  def toggle_enabled
    enabled = ActiveModel::Type::Boolean.new.cast(params.require(:ai_tools_rag_source)[:enabled])
    @record.update!(
      value: (@record.value.presence || @record.default_value).merge('enabled' => enabled),
      default_value: @record.default_value.merge('enabled' => enabled)
    )
    render_record
  end

  # Freezes/unfreezes crawling without changing search visibility or deleting chunks.
  def toggle_reindex
    reindex_enabled = ActiveModel::Type::Boolean.new.cast(params.require(:ai_tools_rag_source)[:reindex_enabled]) != false
    @record.update!(
      value: (@record.value.presence || @record.default_value).merge('reindex_enabled' => reindex_enabled),
      default_value: @record.default_value.merge('reindex_enabled' => reindex_enabled)
    )
    render_record
  end

  def latest_indexed_sites
    run = AiToolsRagRun.where(account_id: Current.account.id, status: 'success')
                   .where.not(per_site: nil).latest_first.first
    per_site = run&.per_site
    return {} unless per_site.is_a?(Hash)

    per_site.to_h { |site, data| [normalize_url(site), data.is_a?(Hash) ? data['pages'].to_i : data.to_i] }
  end

  # per_site keys are crawl origins or file keys; compare them as normalized URL keys.
  def source_key(record)
    config = record.value.presence || record.default_value
    config['source_key'].presence || config['url'].presence || "file://#{record.id}"
  end

  def normalize_url(value)
    value.to_s.strip.downcase.sub(%r{\A(https?://)www\.}, '\1').sub(%r{/+\z}, '')
  end

  def requested_files
    raw = params.require(:ai_tools_rag_source)
    files = raw[:files]
    return [] unless files.respond_to?(:to_ary) && source_type(raw.to_unsafe_h) == 'file'

    files.to_ary.filter_map do |file|
      file = file.respond_to?(:to_unsafe_h) ? file.to_unsafe_h.with_indifferent_access : file.to_h.with_indifferent_access
      next if file[:file_data].to_s.blank?

      file.slice(:filename, :content_type, :file_data)
    end
  end

  # Keeps keys this form does not manage (e.g. maxDepth) when editing an existing source.
  def build_attributes(record, raw_override: nil)
    raw = raw_override || params.require(:ai_tools_rag_source)
    existing = record ? (record.value.presence || record.default_value) : {}
    type = SOURCE_TYPES.include?(raw[:source_type].to_s) ? raw[:source_type].to_s : source_type(existing)
    config = existing.merge(
      'type' => 'rag_site', 'source_type' => type,
      'enabled' => ActiveModel::Type::Boolean.new.cast(raw[:enabled]) != false,
      'exclude' => Array(raw[:exclude]).map { |path| path.to_s.strip }.compact_blank.first(50),
      'maxPages' => raw[:max_pages].presence && raw[:max_pages].to_i, 'selector' => raw[:selector].to_s.strip
    )
    if raw.key?(:reindex_enabled)
      config['reindex_enabled'] = ActiveModel::Type::Boolean.new.cast(raw[:reindex_enabled]) != false
    end

    if type == 'file'
      config['source_key'] = existing['source_key'].presence || "file://#{SecureRandom.uuid}"
      config.delete('url')
    else
      config['url'] = raw[:url].to_s.strip
      config['source_key'] = config['url']
    end

    config.compact
    { name: raw[:name].to_s.strip, default_value: config, value: config, is_active: true }
  end

  def save_file_content!(record)
    raw = params.require(:ai_tools_rag_source)
    return destroy_file!(record) unless source_type(record.value.presence || record.default_value) == 'file'

    file_data = raw[:file_data].to_s
    plain_text = raw[:content].to_s
    return false if file_data.blank? && plain_text.blank? && record.rag_file.present?
    return false if file_data.blank? && record.rag_file && plain_text == record.rag_file.content
    if file_data.present? || plain_text.present?
      AiTools::RagReindexQuota.ensure_available!(
        Current.account.id, message: 'Not enough AI credits to index this file. Please top up AI credits and try again.'
      )
    end

    if file_data.blank? && plain_text.blank?
      record.errors.add(:base, 'Upload a supported document or text file for this source.')
      raise ActiveRecord::RecordInvalid, record
    end

    filename = File.basename(raw[:filename].to_s.tr('\\', '/').presence || record.rag_file&.filename || 'uploaded.txt')
    result = save_uploaded_file!(record, file_data: file_data, plain_text: plain_text,
                                         filename: filename, content_type: raw[:content_type].to_s)
    @upload = result if result.is_a?(AiToolsRagUpload)
    result
  end

  # Numbers repeated file names, since new file sources have no name input to resolve a clash.
  def unused_source_name(base)
    name = base.first(100)
    number = 1
    name = "#{base.first(94)} (#{number += 1})" while record_scope.exists?(name: name)
    name
  end

  # Validates one file's size/type and stores it as a queued upload or editable text file.
  def save_uploaded_file!(record, file_data:, plain_text:, filename:, content_type:)
    limits = Ai::RagUploadSettings.settings_for(record.account_id)
    bytes = file_data.present? ? decode_file_data!(file_data, record) : plain_text_bytes(plain_text)
    if bytes && bytes.bytesize > limits['max_file_bytes']
      record.errors.add(:base, "File is too large (maximum #{ActiveSupport::NumberHelper.number_to_human_size(limits['max_file_bytes'])}).")
      raise ActiveRecord::RecordInvalid, record
    end

    unless AiToolsRagFile.text_filename?(filename)
      record.errors.add(:base, 'Unsupported file type. Upload a PDF, DOC, DOCX, PPTX, XLSX, ODT, TXT, MD, CSV, JSON, XML, YAML, LOG, HTML or audio/video file.')
      raise ActiveRecord::RecordInvalid, record
    end

    enforce_daily_limit!(record)
    AiToolsRagUpload.create!(account_id: record.account_id, source_id: record.id,
                             filename: filename, content_type: content_type.presence,
                             byte_size: bytes.bytesize, raw_content: bytes,
                             status: 'queued', stage: 'queued', progress: 0, total: 1)
  end

  def enforce_daily_limit!(record)
    # Held until the transaction ends, so parallel uploads cannot both take the last slot.
    AiToolsRagUpload.connection.execute(
      AiToolsRagUpload.sanitize_sql_array(['SELECT pg_advisory_xact_lock(hashtext(?))', "rag_daily_limit:#{record.account_id}"])
    )
    daily = Ai::ReindexCooldown.daily_status(record.account_id)
    return unless daily[:reached]

    record.errors.add(:base, "Daily re-index limit reached (#{daily[:used]} of #{daily[:limit]} runs and uploads in the last 24 hours).")
    raise ActiveRecord::RecordInvalid, record
  end

  def plain_text_bytes(text)
    text = text.encode('UTF-8', invalid: :replace, undef: :replace, replace: '') unless text.valid_encoding?
    text.b
  end

  def decode_file_data!(value, record)
    data = value.to_s.sub(/\Adata:[^;]+;base64,/, '').gsub(/\s+/, '')
    Base64.strict_decode64(data)
  rescue ArgumentError
    record.errors.add(:base, 'Invalid file upload.')
    raise ActiveRecord::RecordInvalid, record
  end

  def destroy_file!(record)
    record.rag_file&.destroy!
    false
  end
end

