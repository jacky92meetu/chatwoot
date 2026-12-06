class Api::V1::Accounts::N8nAiUnansweredQueriesController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?
  before_action :fetch_query, only: [:update, :destroy, :analyze, :approve, :manual_fix, :reject, :approve_spoke, :test_spoke, :test_faq]
  before_action :ensure_fix_enabled, only: [:analyze, :manual_fix, :approve_spoke, :test_spoke, :test_faq]

  PER_PAGE = 25
  # The approve charge is superadmin-only (see SuperAdmin::AiPackagesController#update_gap_feature).
  ACCOUNT_SETTING_KEYS = %w[autoFix].freeze

  def index
    scope = filtered_scope
    page = [params[:page].to_i, 1].max
    records = scope.latest_first.offset((page - 1) * PER_PAGE).limit(PER_PAGE).to_a
    render json: {
      payload: serialize(records),
      meta: { count: scope.count, open_count: base_scope.where(status: 'open').count,
              suggested_count: base_scope.where(fix_status: 'ready', status: 'open').count, page: page, per_page: PER_PAGE,
              daily_analysis: N8nAiUnansweredQuery.daily_analysis_limit(Current.account.id),
              fix_credits_total: base_scope.sum(:fix_credits_charged).to_i,
              fix_credits_month: base_scope.where(analysed_at: Time.current.beginning_of_month..).sum(:fix_credits_charged).to_i }
    }
  end

  def settings
    render json: settings_payload
  end

  def update_settings
    Ai::GapSettings.update!(Current.account.id, params.fetch(:settings, {}).permit(*ACCOUNT_SETTING_KEYS).to_h)
    render json: settings_payload
  end

  def analyze
    return render json: { error: 'This gap type cannot be fixed with more knowledge-base content.' }, status: :unprocessable_entity unless @query.analyzable?
    return render json: { error: 'The daily limit of AI analyses has been reached.' }, status: :unprocessable_entity if @query.daily_analysis_cap_reached?
    return render json: { error: 'An analysis is already running or approved.' }, status: :unprocessable_entity unless @query.queue_analysis!(data_url: params[:data_url])

    render json: serialize([@query.reload]).first
  end

  def approve
    Ai::GapFaqWriter.new(@query, user: Current.user, question: params[:question], answer: params[:answer], url: params[:url]).call
    render json: serialize([@query.reload]).first
  rescue Ai::GapFaqWriter::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def manual_fix
    Ai::GapFaqWriter.new(@query, user: Current.user, question: params[:question], answer: params[:answer], url: params[:url], manual: true).call
    render json: serialize([@query.reload]).first
  rescue Ai::GapFaqWriter::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def approve_spoke
    Ai::GapSpokeWriter.new(@query, user: Current.user, draft: spoke_params).call
    render json: serialize([@query.reload]).first
  rescue Ai::GapSpokeWriter::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def test_spoke
    result = Ai::GapSpokeTester.new(@query, draft: spoke_params).call
    render json: result.merge(tests: { used: @query.reload.ai_analysis.to_h['spoke_tests'].to_i, limit: test_limits[:spoke] })
  rescue Ai::GapSpokeTester::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def test_faq
    question = params[:question].to_s.strip.presence || @query.question
    key = ['gap-test-faq', Current.account.id, Digest::SHA1.hexdigest(question)]
    result = Rails.cache.read(key)
    cached = result.present?
    result ||= run_limited_faq_test(question, key)
    return unless result

    @query.reload
    render json: result.merge(tests: faq_tests_status, answers: @query.ai_analysis.to_h['faq_answers'].to_a, cached: cached)
  end

  def reject
    return render json: { error: 'Auto-fixed suggestions cannot be rejected.' }, status: :unprocessable_entity if @query.fix_auto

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

  def faq_tests_status
    { used: @query.ai_analysis.to_h['faq_tests'].to_i, limit: Ai::GapSettings.for(Current.account.id)['maxFaqTests'].to_i }
  end

  # Only real LLM runs count towards the per-gap limit; the answer is kept so an earlier one can be picked again.
  def run_limited_faq_test(question, key)
    limit = Ai::GapSettings.for(Current.account.id)['maxFaqTests'].to_i
    @query.with_lock do
      analysis = @query.ai_analysis.to_h
      used = analysis['faq_tests'].to_i
      if limit.positive? && used >= limit
        render json: { error: "Ask-the-AI limit reached (#{limit}).", tests: { used: used, limit: limit } }, status: :unprocessable_entity
        return nil
      end

      result = run_faq_test(question)
      Rails.cache.write(key, result, expires_in: 10.minutes)
      entry = result.slice(:reply, :source, :usable).stringify_keys.merge('question' => question, 'at' => Time.current.iso8601)
      @query.update!(ai_analysis: analysis.merge('faq_tests' => used + 1, 'faq_answers' => (analysis['faq_answers'].to_a + [entry]).last(10)))
      result
    end
  end

  # A FAQ question is always a knowledge-base question, so the intent LLM call is skipped.
  def run_faq_test(question)
    result = Ai::HubPlayground.new(account: Current.account, message: question, log_gaps: false, skip_intent: true).call
    sources = Array(result.dig(:trace, :rag_sources))
    { reply: result[:reply], source: result[:source], rag_sources: sources,
      usable: result[:reply].present? && !result[:handoff] && sources.present? }
  end

  def spoke_params
    params.permit(:name, :description, :url, :ai_output_instruction).to_h
  end

  def ensure_fix_enabled
    return if Ai::GapFeature.fix_enabled?(Current.account.id)

    render json: { error: 'Knowledge gap fixing is disabled for this account.' }, status: :forbidden
  end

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
    { settings: Ai::GapSettings.for(Current.account.id), default_model: engine_config.to_h['chatModel'].to_s,
      feature: Ai::GapFeature.payload(Current.account.id) }
  end

  def test_limits
    settings = Ai::GapSettings.for(Current.account.id)
    { faq: settings['maxFaqTests'].to_i, spoke: settings['maxSpokeTests'].to_i }
  end

  def serialize(records)
    occurrences = base_scope.where(question_normalized: records.map(&:question_normalized).uniq)
                            .group(:question_normalized).count
    records.map do |record|
      record.as_json(only: %i[id origin conversation_id inbox_id question reason outcome intent route source model attempts
                              context_count rag_sources handoff_requested status resolved_at created_at fix_status
                              ai_analysis analysed_at fix_approved_at fix_credits_charged fix_auto fix_analysis_count])
            .merge('occurrences' => occurrences.fetch(record.question_normalized, 1),
                   'analyzable' => record.analyzable?,
                   'can_analyse' => record.analysis_allowed?,
                   'test_limits' => test_limits,
                   'ai_analysis' => record.ai_analysis.to_h.except('cost_usd'))
    end
  end
end
