class Api::V1::Accounts::AiToolsAiUnansweredQueriesController < Api::V1::Accounts::BaseController
  include AiAvailabilityGuard
  before_action :check_admin_authorization?
  before_action :ensure_ai_enabled!, only: [:analyze, :approve, :manual_fix, :revert, :approve_spoke, :test_spoke, :test_faq,
                                            :test_draft, :add_intent_keyword, :duplicates]
  rescue_from Ai::ActionCharges::InsufficientCreditsError do |error|
    render json: { error: error.message }, status: :unprocessable_entity
  end
  before_action :fetch_query, only: [:update, :destroy, :analyze, :approve, :manual_fix, :reject, :approve_spoke, :test_spoke, :test_faq, :test_draft, :add_intent_keyword, :duplicates, :revert]
  before_action :ensure_fix_enabled, only: [:analyze, :manual_fix, :approve_spoke, :test_spoke, :test_faq, :test_draft, :add_intent_keyword]

  DEFAULT_PER_PAGE = 20
  MAX_PER_PAGE = 100
  # The approve charge is superadmin-only (see SuperAdmin::AiPackagesController#update_gap_feature).
  ACCOUNT_SETTING_KEYS = %w[autoFix autoApprove].freeze

  def index
    scope = filtered_scope
    page = [params[:page].to_i, 1].max
    per_page = per_page_param
    ordered = params[:sort] == 'repeated' ? scope.most_repeated_first : scope.latest_first
    records = ordered.offset((page - 1) * per_page).limit(per_page).to_a
    render json: {
      payload: serialize(records),
      meta: { count: scope.count, open_count: base_scope.where(status: 'open').count,
              suggested_count: base_scope.where(fix_status: 'ready', status: 'open').count, page: page, per_page: per_page,
              daily_analysis: AiToolsAiUnansweredQuery.daily_analysis_limit(Current.account.id),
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

    Ai::ActionCharges.ensure_credits!(Current.account.id, 'gap_suggest')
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

  def revert
    Ai::GapFixReverter.new(@query).call
    render json: serialize([@query.reload]).first
  rescue Ai::GapFixReverter::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def duplicates
    found = Ai::GapDuplicateCheck.new(@query, kind: params[:kind], question: params[:question], url: params[:url],
                                              name: params[:name], description: params[:description],
                                              keyword: params[:keyword], keywords: params[:keywords]).call
    render json: { duplicates: found }
  end

  def add_intent_keyword
    Ai::GapIntentFixer.new(@query, user: Current.user, keywords: params[:keywords].presence || params[:keyword],
                                   description: params[:description], rule_id: params[:rule_id],
                                   reply: params[:reply], name: params[:name]).call
    render json: serialize([@query.reload]).first
  rescue Ai::GapIntentFixer::Error => e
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

  # Dry run of the AI reply with the unsaved draft answer (or the page at the draft URL) injected as context.
  # Nothing is stored or indexed.
  def test_draft
    question = params[:question].to_s.strip
    answer = params[:answer].to_s.strip
    url = params[:url].to_s.strip
    return render json: { error: 'Enter a question and an answer or a URL.' }, status: :unprocessable_entity if question.blank? || (answer.blank? && url.blank?)

    page_text = answer.blank? ? fetch_draft_page(url) : nil
    return if performed?

    @query.with_lock { run_limited_draft_test(question, answer.presence || page_text, url) }
  end

  def reject
    return render json: { error: 'Auto-fixed suggestions cannot be rejected.' }, status: :unprocessable_entity if @query.fix_auto

    return render json: { error: 'Only suggested fixes that are ready can be rejected.' }, status: :unprocessable_entity unless @query.fix_status == 'ready'

    @query.update!(fix_status: 'rejected')
    render json: serialize([@query]).first
  end

  def update
    status = params.dig(:ai_tools_ai_unanswered_query, :status).to_s
    return render json: { error: 'Invalid status' }, status: :unprocessable_entity unless AiToolsAiUnansweredQuery::STATUSES.include?(status)

    @query.update!(status: status,
                   resolved_at: status == 'open' ? nil : Time.current,
                   resolved_by_id: status == 'open' ? nil : Current.user.id)
    render json: serialize([@query]).first
  end

  def destroy
    @query.destroy!
    head :no_content
  end

  def bulk
    action = params[:bulk_action].to_s
    scope = bulk_scope
    return render json: { error: 'No records selected' }, status: :unprocessable_entity if scope.none?

    ids = scope.pluck(:id)
    return bulk_delete(scope, ids) if action == 'delete'

    status = { 'resolve' => 'resolved', 'ignore' => 'ignored', 'open' => 'open' }[action]
    unless status
      return render json: { error: 'Unsupported bulk action' }, status: :unprocessable_entity
    end

    scope.update_all(status: status, resolved_at: status == 'open' ? nil : Time.current,
                     resolved_by_id: status == 'open' ? nil : Current.user.id)
    render json: { updated: ids.size, ids: ids, status: status }
  end

  def bulk_scope
    ids = Array(params[:ids]).flat_map { |id| id.to_s.split(',') }.compact_blank
    return base_scope.where(id: ids) if ids.any? && !select_all?
    return filtered_scope if select_all?

    base_scope.none
  end

  def select_all?
    ActiveModel::Type::Boolean.new.cast(params[:select_all]) == true
  end

  def bulk_delete(scope, ids)
    scope.destroy_all
    render json: { deleted: ids.size, ids: ids }
  end

  private

  def per_page_param
    value = params[:per_page].to_i
    value.positive? ? [value, MAX_PER_PAGE].min : DEFAULT_PER_PAGE
  end

  # Tests accumulate per question: every gap row with the same question shares one counter per test type.
  def question_tests(key)
    AiToolsAiUnansweredQuery.where(account_id: @query.account_id, question_normalized: @query.question_normalized)
                        .pluck(:ai_analysis).sum { |analysis| analysis.to_h[key].to_i }
  end

  def faq_tests_status
    { used: question_tests('faq_tests'), limit: Ai::GapSettings.for(Current.account.id)['maxFaqTests'].to_i }
  end

  # Only real LLM runs count towards the per-gap limit; the answer is kept so an earlier one can be picked again.
  def run_limited_faq_test(question, key)
    limit = Ai::GapSettings.for(Current.account.id)['maxFaqTests'].to_i
    @query.with_lock do
      analysis = @query.ai_analysis.to_h
      used = question_tests('faq_tests')
      if limit.positive? && used >= limit
        render json: { error: "Ask-the-AI limit reached (#{limit}).", tests: { used: used, limit: limit } }, status: :unprocessable_entity
        return nil
      end

      Ai::ActionCharges.ensure_credits!(Current.account.id, 'gap_faq_test')
      result = run_faq_test(question)
      Ai::ActionCharges.charge!(Current.account.id, 'gap_faq_test')
      Rails.cache.write(key, result, expires_in: 10.minutes)
      entry = result.slice(:reply, :source, :usable).stringify_keys.merge('question' => question, 'at' => Time.current.iso8601)
      @query.update!(ai_analysis: analysis.merge('faq_tests' => analysis['faq_tests'].to_i + 1, 'faq_answers' => (analysis['faq_answers'].to_a + [entry]).last(10)))
      result
    end
  end

  # A FAQ question is always a knowledge-base question, so the intent LLM call is skipped.
  def run_faq_test(question)
    result = Ai::HubPlayground.new(account: Current.account, message: question, log_gaps: false, skip_intent: true,
                                   limited: false, source: 'gap_faq_test').call
    sources = Array(result.dig(:trace, :rag_sources))
    { reply: result[:reply], source: result[:source], rag_sources: sources,
      usable: result[:reply].present? && !result[:handoff] && sources.present? }
  end

  def run_limited_draft_test(question, text, url)
    settings = Ai::GapSettings.for(Current.account.id)
    limit = settings['maxFaqTests'].to_i
    analysis = @query.ai_analysis.to_h
    used = question_tests('draft_tests')
    if limit.positive? && used >= limit
      return render json: { error: "Test limit reached (#{limit}).", tests: { used: used, limit: limit } }, status: :unprocessable_entity
    end

    Ai::ActionCharges.ensure_credits!(Current.account.id, 'gap_draft_test')
    result = run_draft_test(question, text, url, skip_intent: settings['draftTestSkipIntent'] == true)
    Ai::ActionCharges.charge!(Current.account.id, 'gap_draft_test')
    @query.update!(ai_analysis: analysis.merge('draft_tests' => analysis['draft_tests'].to_i + 1))
    render json: result.merge(tests: { used: used + 1, limit: limit })
  end

  def run_draft_test(question, text, url, skip_intent:)
    draft = "Q: #{question}\nA: #{text}"
    draft += "\nSource: #{url}" if url.present?
    result = Ai::HubPlayground.new(account: Current.account, message: question, log_gaps: false, skip_intent: skip_intent,
                                   extra_context: draft, limited: false, source: 'gap_draft_test').call
    # The draft is only read on the knowledge base route; intents and API tools answer without it.
    uses_draft = result[:route] == 'rag' && result[:source] == 'ai_tools-rag'
    { reply: result[:reply], source: result[:source], handoff: result[:handoff], route: result[:route], intent: result[:intent],
      uses_draft: uses_draft, usable: uses_draft && result[:reply].present? && !result[:handoff] }
  end

  def fetch_draft_page(url)
    Ai::GapPageText.fetch(url)
  rescue Ai::GapPageText::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
    nil
  end

  def spoke_params
    params.permit(:name, :description, :url, :ai_output_instruction).to_h
  end

  def ensure_fix_enabled
    return if Ai::GapFeature.fix_enabled?(Current.account.id)

    render json: { error: 'Knowledge gap fixing is disabled for this account.' }, status: :forbidden
  end

  def base_scope
    AiToolsAiUnansweredQuery.where(account_id: Current.account.id)
  end

  def filtered_scope
    scope = base_scope
    scope = scope.where(status: params[:status]) if AiToolsAiUnansweredQuery::STATUSES.include?(params[:status].to_s)
    scope = scope.where(origin: params[:origin]) if AiToolsAiUnansweredQuery::ORIGINS.include?(params[:origin].to_s)
    scope = scope.where(reason: params[:reason]) if AiToolsAiUnansweredQuery::REASONS.include?(params[:reason].to_s)
    scope = scope.where(fix_status: params[:fix_status]) if AiToolsAiUnansweredQuery::FIX_STATUSES.include?(params[:fix_status].to_s)
    term = params[:q].to_s.strip
    scope = scope.where('question ILIKE :q OR reason ILIKE :q OR source ILIKE :q', q: "%#{term}%") if term.present?
    scope
  end

  def fetch_query
    @query = base_scope.find(params[:id])
  end

  def settings_payload
    engine = AiToolsHubConfig.find_by(account_id: Current.account.id, config_type: 'rag_engine', is_active: true)
    engine_config = engine && (engine.value.presence || engine.default_value)
    { settings: Ai::GapSettings.for(Current.account.id), default_model: engine_config.to_h['chatModel'].to_s,
      feature: Ai::GapFeature.payload(Current.account.id),
      action_charges: Ai::ActionCharges.charges_for(Current.account.id) }
  end

  def test_limits
    settings = Ai::GapSettings.for(Current.account.id)
    { faq: settings['maxFaqTests'].to_i, spoke: settings['maxSpokeTests'].to_i }
  end

  def question_tests_for(record, key)
    @question_tests ||= Hash.new do |hash, (account_id, normalized, k)|
      hash[[account_id, normalized, k]] = AiToolsAiUnansweredQuery.where(account_id: account_id, question_normalized: normalized)
                                                              .pluck(:ai_analysis).sum { |analysis| analysis.to_h[k].to_i }
    end
    @question_tests[[record.account_id, record.question_normalized, key]]
  end

  def serialize(records)
    occurrences = base_scope.where(question_normalized: records.map(&:question_normalized).uniq)
                            .group(:question_normalized).count
    conversation_ids = records.filter_map(&:conversation_id).uniq
    existing_display_ids = Conversation.where(account_id: Current.account.id, display_id: conversation_ids)
                                       .pluck(:display_id).to_set
    similar_gaps = Ai::GapClusterer.new(Current.account.id).similar_for(records)
    source_labels = Ai::RagSourceLabels.new(Current.account.id)
    records.map do |record|
      record.as_json(only: %i[id origin conversation_id inbox_id source_message_id question reason outcome intent route source
                              model attempts context_count rag_sources handoff_requested status resolved_at created_at
                              fix_status ai_analysis analysed_at fix_approved_at fix_credits_charged fix_auto
                              fix_analysis_count])
            .merge('conversation_display_id' => existing_display_ids.include?(record.conversation_id) ? record.conversation_id : nil,
                   'rag_source_labels' => source_labels.labels_for(record.rag_sources),
                   'occurrences' => occurrences.fetch(record.question_normalized, 1),
                   'similar_gaps' => similar_gaps.fetch(record.id, []),
                   'test_counts' => { 'faq' => question_tests_for(record, 'faq_tests'), 'draft' => question_tests_for(record, 'draft_tests') },
                   'analyzable' => record.analyzable?,
                   'can_analyse' => record.analysis_allowed?,
                   'test_limits' => test_limits,
                   'ai_analysis' => record.ai_analysis.to_h.except('cost_usd'))
    end
  end
end
