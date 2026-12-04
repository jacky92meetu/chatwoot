class Api::V1::Accounts::N8nAiUnansweredQueriesController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?
  before_action :fetch_query, only: [:update, :destroy]

  PER_PAGE = 25

  def index
    scope = filtered_scope
    page = [params[:page].to_i, 1].max
    records = scope.latest_first.offset((page - 1) * PER_PAGE).limit(PER_PAGE).to_a
    render json: {
      payload: serialize(records),
      meta: { count: scope.count, open_count: base_scope.where(status: 'open').count, page: page, per_page: PER_PAGE }
    }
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
    scope = scope.where(reason: params[:reason]) if N8nAiUnansweredQuery::REASONS.include?(params[:reason].to_s)
    scope
  end

  def fetch_query
    @query = base_scope.find(params[:id])
  end

  def serialize(records)
    occurrences = base_scope.where(question_normalized: records.map(&:question_normalized).uniq)
                            .group(:question_normalized).count
    records.map do |record|
      record.as_json(only: %i[id conversation_id inbox_id question reason outcome intent route source model attempts
                              context_count rag_sources handoff_requested status resolved_at created_at])
            .merge('occurrences' => occurrences.fetch(record.question_normalized, 1))
    end
  end
end
