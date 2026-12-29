class Api::V1::Accounts::AiToolsRagRunsController < Api::V1::Accounts::BaseController
  include AiAvailabilityGuard
  before_action :check_admin_authorization?
  before_action :ensure_ai_enabled!, only: :create

  RUN_LIMIT = 10
  PAGE_PREVIEW_LIMIT = 20

  def index
    batch = engine_value['embeddingBatchModel'].present?
    AiToolsRagRun.expire_stale!(Current.account.id, batch: batch)
    runs = AiToolsRagRun.where(account_id: Current.account.id).latest_first.limit(RUN_LIMIT).to_a
    running = runs.any? { |run| %w[running paused].include?(run.status) }
    render json: {
      runs: serialize_runs(runs), stats: stats, engine: engine, running: running,
      busy: running, busy_by_other: false,
      reindex_quota: AiTools::RagReindexQuota.status(Current.account.id),
      daily_limit: Ai::ReindexCooldown.daily_status(Current.account.id),
      wait_seconds: Ai::ReindexCooldown.wait_seconds(Current.account.id)
    }
  end

  def create
    run = AiTools::RagIndexer.new(Current.account, Current.user).start!(fresh: ActiveModel::Type::Boolean.new.cast(params[:fresh]))
    render json: serialize_run(run, nil), status: :accepted
  rescue AiTools::RagIndexer::Error, AiTools::Limits::LimitError => e
    render json: { error: e.message }, status: e.respond_to?(:status) ? e.status : :unprocessable_entity
  end

  private

  def serialize_runs(runs)
    runs.each_with_index.map do |run, index|
      previous = runs.drop(index + 1).find { |candidate| candidate.status == 'success' }
      serialize_run(run, previous)
    end
  end

  def serialize_run(run, previous)
    added, removed = page_changes(run, previous)
    run.as_json(only: %i[id status fresh started_at finished_at pages chunks per_site error stage pages_total pages_done
                         pages_changed pages_reused chunks_embedded chunks_reused current_site current_page progress_at
                         embedding_tokens embedding_credits_charged pending_pages pending_chunks paused_at pause_reason]).merge(
                           duration_seconds: run.duration_seconds,
                           added_pages: added.first(PAGE_PREVIEW_LIMIT), added_count: added.size,
                           removed_pages: removed.first(PAGE_PREVIEW_LIMIT), removed_count: removed.size
                         )
  end

  def page_changes(run, previous)
    return [[], []] unless run.status == 'success' && previous

    current = Array(run.page_list)
    before = Array(previous.page_list)
    [current - before, before - current]
  end

  def stats
    account_id = Current.account.id
    totals = connection.select_one(sanitize(
                                     'SELECT count(*) AS chunks, count(DISTINCT metadata->>\'source\') AS pages FROM ai_tools_docs WHERE account_id = ?', account_id
                                   ))
    sites = connection.select_all(sanitize(<<~SQL.squish, account_id)).to_a
      SELECT metadata->>'site' AS site, count(DISTINCT metadata->>'source') AS pages, count(*) AS chunks
      FROM ai_tools_docs WHERE account_id = ? GROUP BY 1 ORDER BY 1
    SQL
    { chunks: totals['chunks'].to_i, pages: totals['pages'].to_i, sites: sites }
  end

  def engine
    engine_value.slice('engine', 'embeddingModel', 'chatModel', 'topK')
  end

  def engine_value
    @engine_value ||= begin
      record = AiToolsHubConfig.find_by(account_id: Current.account.id, config_type: 'rag_engine', is_active: true)
      record ? (record.value.presence || record.default_value) : {}
    end
  end

  def connection
    AiToolsRagRun.connection
  end

  def sanitize(sql, *binds)
    AiToolsRagRun.sanitize_sql_array([sql, *binds])
  end
end
