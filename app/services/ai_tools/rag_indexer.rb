# Starts a RAG re-index for one account by recording a run and enqueueing the crawl/embed job.
class AiTools::RagIndexer
  class Error < StandardError
    attr_reader :status

    def initialize(message, status: :unprocessable_entity)
      super(message)
      @status = status
    end
  end

  def initialize(account, user)
    @account = account
    @user = user
  end

  # fresh: true forgets what was indexed before, so every website/URL page is crawled and embedded again.
  # The live index stays in place until the new one is ready and swapped in.
  def start!(fresh: false)
    fresh = ActiveModel::Type::Boolean.new.cast(fresh) == true
    raise Error.new('Account is suspended.', status: :forbidden) if @account.suspended?
    raise Error.new(Ai::Availability::DISABLED_MESSAGE, status: :forbidden) if Ai::Availability.disabled?(@account.id)

    AiToolsRagRun.expire_stale!(@account.id, batch: batch_embeddings?)
    discard_paused_run! if fresh
    paused = AiToolsRagRun.paused.where(account_id: @account.id).latest_first.first
    if paused
      unless AiTools::RagReindexQuota.available?(@account.id)
        raise Error.new('A RAG re-index is paused. Top up AI credits to resume it.', status: :too_many_requests)
      end

      paused.update!(status: 'running', paused_at: nil, pause_reason: nil,
                     pending_pages: 0, pending_chunks: 0)
      Ai::RagIndexJob.perform_later(@account.id, paused.id)
      return paused
    end

    ensure_ready!
    AiTools::RagReindexQuota.check_for_run!(@account.id, crawlable_sources)
    reset_ledger! if fresh
    run = create_run!(fresh: fresh)
    Ai::RagIndexJob.perform_later(@account.id, run.id)
    run
  end

  def crawlable_sources
    AiToolsRagSource.where(account_id: @account.id, is_active: true).filter_map do |source|
      config = source.value.presence || source.default_value
      type = config['source_type'].presence || 'website'
      next if type == 'file' || config['enabled'] == false

      { hub_config_id: source.id, source_key: config['source_key'].presence || config['url'].to_s }
    end
  end

  private

  def discard_paused_run!
    AiToolsRagRun.paused.where(account_id: @account.id).update_all(
      status: 'failed', finished_at: Time.current, error: 'Replaced by a fresh re-index.'
    )
  end

  # Keeps file sources, which are only indexed when uploaded and are not part of a re-index.
  def reset_ledger!
    keys = file_source_keys
    sql = if keys.empty?
            'DELETE FROM ai_tools_rag_pages WHERE account_id = ?'
          else
            clauses = keys.map { "(url = ? OR url LIKE ? OR COALESCE(site, '') = ? OR COALESCE(site, '') LIKE ?)" }
            "DELETE FROM ai_tools_rag_pages WHERE account_id = ? AND NOT (#{clauses.join(' OR ')})"
          end
    binds = [@account.id] + keys.flat_map { |key| [key, "#{key}#page=%", key, "#{key}#page=%"] }
    AiToolsRagRun.connection.execute(AiToolsRagRun.sanitize_sql_array([sql, *binds]))
  end

  def file_source_keys
    AiToolsRagSource.where(account_id: @account.id).filter_map do |row|
      config = row.value.presence || row.default_value
      next unless config['source_type'] == 'file'

      config['source_key'].presence || "file://#{row.id}"
    end
  end

  def ensure_ready!
    raise Error, 'The hub is not set up for this account yet.' unless AiToolsTenantRoute.exists?(account_id: @account.id, is_active: true)
    raise Error, 'Add at least one website or URL source before indexing.' unless any_web_sources?
    raise Error, 'All website or URL sources are inactive or have re-index disabled.' unless enabled_sources?

    if AiToolsRagRun.running.exists?(account_id: @account.id)
      raise Error.new('An indexing run is already in progress for this account.', status: :conflict)
    end

    daily = Ai::ReindexCooldown.daily_status(@account.id)
    if daily[:reached]
      raise Error.new("Daily re-index limit reached (#{daily[:used]} of #{daily[:limit]} runs and uploads in the last 24 hours).",
                      status: :too_many_requests)
    end

    last = AiToolsRagRun.where(account_id: @account.id).latest_first.first
    interval = Ai::ReindexCooldown.duration(@account.id)
    return unless last && last.started_at > interval.ago

    wait = ((last.started_at + interval) - Time.current).ceil
    raise Error.new("Please wait #{wait} seconds before starting another run.", status: :too_many_requests)
  end

  def any_web_sources?
    AiToolsRagSource.where(account_id: @account.id, is_active: true).any? do |source|
      config = source.value.presence || source.default_value
      (config['source_type'].presence || 'website') != 'file'
    end
  end

  def enabled_sources?
    AiToolsRagSource.where(account_id: @account.id, is_active: true).any? do |source|
      config = source.value.presence || source.default_value
      type = config['source_type'].presence || 'website'
      type != 'file' && config['enabled'] != false && config['reindex_enabled'] != false
    end
  end

  def batch_embeddings?
    engine = AiToolsHubConfig.find_by(account_id: @account.id, config_type: 'rag_engine', is_active: true)
    engine.present? && (engine.value.presence || engine.default_value)['embeddingBatchModel'].present?
  end

  def create_run!(fresh: false)
    fresh = ActiveModel::Type::Boolean.new.cast(fresh) == true
    AiToolsRagRun.create!(account_id: @account.id, status: 'running', started_at: Time.current, requested_by: @user&.id, fresh: fresh)
  rescue ActiveRecord::RecordNotUnique
    raise Error.new('An indexing run is already in progress.', status: :conflict)
  end
end
