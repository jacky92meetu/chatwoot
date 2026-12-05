class Api::V1::Accounts::N8nAiUnansweredQueriesController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?
  before_action :fetch_query, only: [:update, :destroy, :analyze, :approve, :reject]

  PER_PAGE = 25
  ANALYZE_ALL_LIMIT = 50

  def index
    scope = filtered_scope
    page = [params[:page].to_i, 1].max
    records = scope.latest_first.offset((page - 1) * PER_PAGE).limit(PER_PAGE).to_a
    render json: {
      payload: serialize(records),
      meta: { count: scope.count, open_count: base_scope.where(status: 'open').count,
              suggested_count: base_scope.where(fix_status: 'ready', status: 'open').count, page: page, per_page: PER_PAGE }
    }
  end

  def settings
    render json: settings_payload
  end

  def update_settings
    Ai::GapSettings.update!(Current.account.id, params.fetch(:settings, {}).permit(*Ai::GapSettings::DEFAULTS.keys).to_h)
    render json: settings_payload
  end

  def analyze
    return render json: { error: 'This gap type cannot be fixed with more knowledge-base content.' }, status: :unprocessable_entity unless @query.analyzable?
    return render json: { error: 'An analysis is already running or approved.' }, status: :unprocessable_entity unless @query.queue_analysis!

    render json: serialize([@query.reload]).first
  end

  def analyze_all
    candidates = base_scope.where(status: 'open', reason: N8nAiUnansweredQuery::ANALYZABLE_REASONS)
                           .where(fix_status: [nil, 'failed']).where("outcome IS NULL OR outcome <> 'quota_blocked'")
                           .latest_first.limit(ANALYZE_ALL_LIMIT * 2).to_a.uniq(&:question_normalized).first(ANALYZE_ALL_LIMIT)
    queued = candidates.count(&:queue_analysis!)
    render json: { queued: queued }
  end

  def approve
    Ai::GapFaqWriter.new(@query, user: Current.user, question: params[:question], answer: params[:answer]).call
    render json: serialize([@query.reload]).first
  rescue Ai::GapFaqWriter::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def reject
    return render json: { error: 'Only suggested fixes that are ready can be rejected.' }, status: :unprocessable_entity unless @query.fix_status == 'ready'

    @query.update!(fix_status: 'rejected')
    render json: serialize([@query]).first
  end

  def update
    status = params.dig(:n8n_ai_unanswered_query, :status).to_s
    return render json: { error: 'Invalid status' }, status: :unprocessable_entity unless N8nAiUnansweredQuery::STATUSES.include?(status)

    @query.update!(status: status,
                   resolved_at: status == 'open' ? nil : Time.current,
                   resolved_by_id: status == 'open' ? nil : Current.user.id)
    render json: serialize([@query]).first
  end

  def destroy
    @query.destroy!
    head :no_content
  end

  private

  def base_scope
    N8nAiUnansweredQuery.where(account_id: Current.account.id)
  end

  def filtered_scope
    scope = base_scope
    scope = scope.where(status: params[:status]) if N8nAiUnansweredQuery::STATUSES.include?(params[:status].to_s)
    scope = scope.where(origin: params[:origin]) if N8nAiUnansweredQuery::ORIGINS.include?(params[:origin].to_s)
    scope = scope.where(reason: params[:reason]) if N8nAiUnansweredQuery::REASONS.include?(params[:reason].to_s)
    scope = scope.where(fix_status: params[:fix_status]) if N8nAiUnansweredQuery::FIX_STATUSES.include?(params[:fix_status].to_s)
    scope
  end

  def fetch_query
    @query = base_scope.find(params[:id])
  end

  def settings_payload
    engine = N8nHubConfig.find_by(account_id: Current.account.id, config_type: 'rag_engine', is_active: true)
    engine_config = engine && (engine.value.presence || engine.default_value)
    { settings: Ai::GapSettings.for(Current.account.id), default_model: engine_config.to_h['chatModel'].to_s }
  end

  def serialize(records)
    occurrences = base_scope.where(question_normalized: records.map(&:question_normalized).uniq)
                            .group(:question_normalized).count
    records.map do |record|
      record.as_json(only: %i[id origin conversation_id inbox_id question reason outcome intent route source model attempts
                              context_count rag_sources handoff_requested status resolved_at created_at fix_status
                              ai_analysis analysed_at fix_approved_at fix_credits_charged])
            .merge('occurrences' => occurrences.fetch(record.question_normalized, 1),
                   'analyzable' => record.analyzable?,
                   'analysis_cost_usd' => record.analysis_cost_usd&.to_f)
    end
  end
end
