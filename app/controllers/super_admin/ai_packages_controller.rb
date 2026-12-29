class SuperAdmin::AiPackagesController < SuperAdmin::ApplicationController
  def index
    @monitor = AiTools::PackageMonitor.new
    @filters = { q: params[:q].to_s.strip, mode: params[:mode].to_s, alert: params[:alert].to_s }
    @summary = @monitor.summary
    @rows = filtered_rows(@monitor.rows)
    @orphan_instances = Whatsapp::OrphanInstanceCleanup.new.preview
    @packages = AiTools::PackageCatalog.packages
    @package_info = @rows.to_h { |row| [row.account.id, package_info(row.account.id)] }

    respond_to do |format|
      format.html
      format.json do
        render json: {
          summary: @summary,
          filters: @filters,
          accounts: @rows.map(&:as_json),
          orphan_instances: @orphan_instances
        }
      end
    end
  end

  def usage_report
    @report = Ai::UsageCostReport.new(month: params[:month])
    @month = @report.month_start.strftime('%Y-%m')
    @price = params[:price].to_s.strip.presence&.to_f

    respond_to do |format|
      format.html
      format.csv { send_data usage_report_csv, filename: "ai-usage-#{@month}.csv", type: 'text/csv' }
    end
  end

  def rag_eval_report
    @runs = AiToolsRagEvalRun.includes(:account).order(started_at: :desc).limit(100)
    @package_names = AiToolsAiPackage.pluck(:slug, :name).to_h
  end

  def cost_calculator
    refreshing_prices = params[:refresh_prices] == '1'
    Ai::ModelPricing.refresh! if refreshing_prices
    scenario = AiToolsAiCostScenario.find_by(id: params[:scenario_id]) if params[:scenario_id].present?
    source = calculator_source(scenario)
    source = plain_hash(source).except(*Ai::CostCalculator::RUN_COSTS) if refreshing_prices
    source = real_usage_source(source) if params[:real] == '1' && !scenario
    @calculator = build_calculator(source)
    @result = @calculator.result
    @scenario = scenario
    @scenarios = AiToolsAiCostScenario.order(created_at: :desc).limit(100)
    @packages = AiTools::PackageCatalog.packages
    @package_values = package_values_for(scenario)
    @pricing = Ai::ModelPricing.resolve(@calculator.models)
  end

  def save_cost_scenario
    calculator = build_calculator(params.fetch(:calc, {}))
    name = params[:name].to_s.strip
    scenario = AiToolsAiCostScenario.where('LOWER(name) = ?',
                                       name.downcase).order(:id).first || AiToolsAiCostScenario.new(created_by_id: current_super_admin&.id)
    updating = scenario.persisted?
    scenario.assign_attributes(name: name, inputs: calculator.form_values.merge('pkg' => pkg_params, 'currency' => SystemCurrency.code),
                               result: calculator.result)
    if scenario.save
      redirect_to cost_calculator_super_admin_ai_packages_path(scenario_id: scenario.id), notice: updating ? 'Scenario updated.' : 'Scenario saved.'
    else
      redirect_to cost_calculator_super_admin_ai_packages_path(calc: calculator.form_values), alert: scenario.errors.full_messages.to_sentence
    end
  end

  # Pushes the calculator values (limits, models, price and package settings) into a package. Accounts are never synced here.
  def save_cost_to_package
    package = AiToolsAiPackage.find(params[:package_id])
    calculator = build_calculator(params.fetch(:calc, {}))
    package.update!(settings: Ai::CostPackageMapping.settings_for(package, calculator, pkg_params), price: calculator.inputs['price'].to_d)
    redirect_to cost_calculator_super_admin_ai_packages_path(package_id: package.id),
                notice: "Saved to #{package.name}. Accounts using it are not changed yet: use \"Sync accounts\" in AI Packages."
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound => e
    redirect_to cost_calculator_super_admin_ai_packages_path, alert: e.message
  end

  def destroy_cost_scenario
    AiToolsAiCostScenario.find(params[:scenario_id]).destroy
    redirect_to cost_calculator_super_admin_ai_packages_path, notice: 'Scenario deleted.'
  end

  def ai_hub
    @account = Account.find(params[:id])
    @row = AiTools::PackageMonitor.new(Account.where(id: @account.id)).rows.first
    render :ai_hub
  end

  def ai_quota
    account = Account.find(params[:id])
    quota = AiTools::AiQuota.status(account.id)
    render json: quota.merge(rag_reindex_quota: AiTools::RagReindexQuota.status(account.id))
  end

  def ai_usage
    range = super_admin_usage_date_range
    return if performed?

    render json: Ai::UsageSummary.for(Account.find(params[:id]).id, include_cost: true, **range)
  end

  def ai_cache
    render json: Ai::CacheSettings.new(Account.find(params[:id]).id).payload
  end

  def update_ai_cache
    settings = Ai::CacheSettings.new(Account.find(params[:id]).id)
    render json: settings.update!(enabled: params[:cache_enabled], expiry_hours: params[:cache_expiry_hours])
  rescue Ai::CacheSettings::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def clear_ai_cache
    render json: Ai::CacheSettings.new(Account.find(params[:id]).id).clear!
  end

  def reindex_cooldown
    render json: Ai::ReindexCooldown.payload(Account.find(params[:id]).id)
  end

  def update_reindex_cooldown
    account_id = Account.find(params[:id]).id
    Ai::ReindexCooldown.update_max_runs!(account_id, params[:reindex_max_runs_per_day]) if params.key?(:reindex_max_runs_per_day)
    render json: Ai::ReindexCooldown.update!(account_id, params[:reindex_cooldown_minutes])
  rescue Ai::ReindexCooldown::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def playground_limit
    account_id = Account.find(params[:id]).id
    render json: Ai::PlaygroundLimit.payload(account_id).merge(usage: Ai::UsageSummary.for(account_id, include_cost: true))
  end

  def update_playground_limit
    account_id = Account.find(params[:id]).id
    payload = Ai::PlaygroundLimit.update!(account_id, params[:playground_max_replies_per_day])
    render json: payload.merge(usage: Ai::UsageSummary.for(account_id, include_cost: true))
  rescue Ai::PlaygroundLimit::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def spoke_describe
    account_id = Account.find(params[:id]).id
    render json: Ai::SpokeDescribeFeature.payload(account_id).merge(usage: Ai::UsageSummary.for(account_id, include_cost: true))
  end

  def update_spoke_describe
    account_id = Account.find(params[:id]).id
    payload = Ai::SpokeDescribeFeature.update!(account_id, enabled: params[:spoke_ai_describe_enabled],
                                                           max_per_day: params[:spoke_ai_describe_max_per_day])
    render json: payload.merge(usage: Ai::UsageSummary.for(account_id, include_cost: true))
  rescue Ai::SpokeDescribeFeature::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def reply_suggestion
    account_id = Account.find(params[:id]).id
    render json: Ai::ReplySuggestionFeature.payload(account_id).merge(usage: Ai::UsageSummary.for(account_id, include_cost: true))
  end

  def update_reply_suggestion
    account_id = Account.find(params[:id]).id
    payload = Ai::ReplySuggestionFeature.update!(account_id, enabled: params[:reply_suggestion_enabled],
                                                             max_per_day: params[:reply_suggestion_max_per_day])
    render json: payload.merge(usage: Ai::UsageSummary.for(account_id, include_cost: true))
  rescue Ai::ReplySuggestionFeature::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def spoke_limits
    render json: Ai::SpokeLimits.for(Account.find(params[:id]).id)
  end

  def update_spoke_limits
    account_id = Account.find(params[:id]).id
    render json: Ai::SpokeLimits.update!(account_id, params.permit(*Ai::SpokeLimits::DEFAULTS.keys).to_h)
  end

  def spoke_routing
    render json: Ai::SpokeRouting.for(Account.find(params[:id]).id)
  end

  def update_spoke_routing
    account_id = Account.find(params[:id]).id
    render json: Ai::SpokeRouting.update!(account_id, params.permit(*Ai::SpokeRouting::DEFAULTS.keys).to_h)
  end

  def human_takeover
    render json: Ai::HumanTakeover.defaults(Account.find(params[:id]).id)
  end

  def update_human_takeover
    account_id = Account.find(params[:id]).id
    render json: Ai::HumanTakeover.update!(account_id, params.permit(*Ai::HumanTakeover::DEFAULTS.keys).to_h)
  end

  def model_providers
    render json: Ai::ModelProviders.payload(Account.find(params[:id]).id)
  end

  def update_model_providers
    account = Account.find(params[:id])
    result = Ai::ModelProviders.update!(account.id, roles: params[:roles]&.to_unsafe_h, engine: params[:engine]&.to_unsafe_h)
    result.delete(:embedding_changed)
    render json: result
  rescue Ai::ModelProviders::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  # Superadmin-only RAG image understanding settings (the account dashboard cannot edit them).
  def rag_image_settings
    account_id = Account.find(params[:id]).id
    Ai::RagImageSettings.backfill!(account_id)
    render json: Ai::RagImageSettings.payload(account_id)
  end

  def update_rag_image_settings
    render json: Ai::RagImageSettings.update!(Account.find(params[:id]).id, params.fetch(:image, {}))
  rescue Ai::RagImageSettings::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def rag_media_settings
    render json: Ai::RagMediaSettings.payload(Account.find(params[:id]).id)
  end

  def update_rag_media_settings
    render json: Ai::RagMediaSettings.update!(Account.find(params[:id]).id, params.fetch(:media, {}))
  rescue Ai::RagMediaSettings::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def rag_upload_settings
    render json: Ai::RagUploadSettings.payload(Account.find(params[:id]).id)
  end

  def update_rag_upload_settings
    render json: Ai::RagUploadSettings.update!(Account.find(params[:id]).id, params.fetch(:local_upload, {}))
  rescue Ai::RagUploadSettings::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def reindex_schedule
    render json: Ai::ReindexSchedule.payload(Account.find(params[:id]).id)
  end

  def update_reindex_schedule
    render json: Ai::ReindexSchedule.update!(Account.find(params[:id]).id, params[:reindex_schedule])
  rescue Ai::ReindexSchedule::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def ai_handoff
    render json: Ai::HandoffSettings.payload(Account.find(params[:id]).id)
  end

  def update_ai_handoff
    ai_only = ActiveModel::Type::Boolean.new.cast(params[:ai_only_mode]) == true
    render json: Ai::HandoffSettings.update!(Account.find(params[:id]).id, ai_only)
  end

  def gap_feature
    account_id = Account.find(params[:id]).id
    payload = Ai::GapFeature.payload(account_id).merge(gap_spend(account_id))
    render json: payload.merge(usage: Ai::UsageSummary.for(account_id, include_cost: true))
  end

  def ai_action_charges
    account_id = Account.find(params[:id]).id
    render json: Ai::ActionCharges.payload(account_id).merge(usage: Ai::UsageSummary.for(account_id, include_cost: true))
  end

  def update_ai_action_charges
    account_id = Account.find(params[:id]).id
    payload = Ai::ActionCharges.update!(account_id, params[:charges] || params)
    render json: payload.merge(usage: Ai::UsageSummary.for(account_id, include_cost: true))
  rescue Ai::ActionCharges::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def update_gap_feature
    account_id = Account.find(params[:id]).id
    payload = Ai::GapFeature.update!(account_id,
                                     fix_enabled: params[:gap_fix_enabled],
                                     auto_fix_enabled: params[:gap_auto_fix_enabled],
                                     auto_approve_enabled: params[:gap_auto_approve_enabled],
                                     approve_charge_credits: params[:approve_charge_credits],
                                     settings: params.fetch(:settings, {}).permit(*Ai::GapFeature::ADMIN_SETTING_KEYS))
    render json: payload.merge(usage: Ai::UsageSummary.for(account_id, include_cost: true))
  rescue Ai::GapFeature::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def toggle_ai
    account = Account.find(params[:id])
    enabled = Ai::Availability.update!(account.id, enabled: params[:enabled])
    redirect_to super_admin_ai_packages_path,
                notice: "AI #{enabled ? 'enabled' : 'disabled'} for #{account.name}."
  end

  def ai_availability
    render json: Ai::Availability.payload(Account.find(params[:id]).id)
  end

  def update_ai_availability
    enabled = Ai::Availability.update!(Account.find(params[:id]).id, enabled: params[:enabled])
    render json: Ai::Availability.payload(Account.find(params[:id]).id)
  end

  def ai_credits
    account = Account.find(params[:id])
    credit_params = params.require(:ai_credit).permit(:amount, :expires_in_days, :note)
    balance = AiTools::AiQuota.add_credits!(
      account.id, amount: credit_params[:amount],
                  expires_in_days: credit_params[:expires_in_days].presence,
                  note: credit_params[:note], actor_id: current_super_admin.id
    )
    render json: { balance: balance, ai_quota: AiTools::AiQuota.status(account.id) }, status: :created
  rescue ArgumentError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def ai_credits_set
    account = Account.find(params[:id])
    set_params = params.require(:ai_credit_set).permit(:target_balance, :note)
    balance = AiTools::AiQuota.set_credits!(
      account.id, target: set_params[:target_balance],
                  note: set_params[:note], actor_id: current_super_admin.id
    )
    render json: { balance: balance, ai_quota: AiTools::AiQuota.status(account.id) }
  rescue ArgumentError, ActionController::ParameterMissing => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def renew
    account = Account.find(params[:id])
    renewal_date = params[:renewal_date].to_s.strip.presence
    renewal = AiTools::PackageRenewal.new(account, actor: current_super_admin, renewal_date: renewal_date).perform
    notice = if renewal.mode == AiTools::AiQuota::MODE_CREDIT
               action = renewal.reason == 'reset_to_manual_target' ? 'set credits to' : 'added'
               date_note = renewal_date ? " Expires #{renewal_date}." : ''
               "Renewed #{account.name}: #{action} #{renewal.top_up_amount} credits (balance #{renewal.credits_after}).#{date_note}"
             else
               date_note = if renewal.period_start && renewal.period_end
                             " New period starts #{renewal.period_start.to_date}; next cycle starts #{(renewal.period_end + 1.day).to_date}."
                           end
               "Renewed #{account.name}: AI and RAG usage reset for the new cycle.#{date_note}"
             end
    redirect_to super_admin_ai_packages_path, notice: notice
  rescue AiTools::PackageRenewal::Error => e
    redirect_to super_admin_ai_packages_path, alert: e.message
  rescue StandardError => e
    Rails.logger.error("[SuperAdmin::AiPackagesController] renew failed: #{e.class}: #{e.message}")
    # rubocop:disable Rails/I18nLocaleTexts
    redirect_to super_admin_ai_packages_path, alert: 'Could not renew this package.'
    # rubocop:enable Rails/I18nLocaleTexts
  end

  def set_credits
    account = Account.find(params[:id])
    target = params[:target_balance].to_i
    balance = AiTools::AiQuota.set_credits!(
      account.id, target: target, actor_id: current_super_admin.id,
                  note: "Set by superadmin #{current_super_admin.id}"
    )
    redirect_to super_admin_ai_packages_path,
                notice: "Set #{account.name} credits to #{balance}."
  rescue StandardError => e
    Rails.logger.error("[SuperAdmin::AiPackagesController] set credits failed: #{e.class}: #{e.message}")
    # rubocop:disable Rails/I18nLocaleTexts
    redirect_to super_admin_ai_packages_path, alert: 'Could not set credits for this account.'
    # rubocop:enable Rails/I18nLocaleTexts
  end

  def cleanup_whatsapp_instances
    cleanup = Whatsapp::OrphanInstanceCleanup.new
    preview = cleanup.preview
    removed = cleanup.purge!
    Rails.logger.info(
      "[SuperAdmin::AiPackagesController] orphan cleanup actor=#{current_super_admin.id} removed=#{removed.join(',')}"
    )
    notice = if removed.any?
               "Removed #{removed.length} orphan WhatsApp instance(s)."
             elsif preview.any?
               'Orphan instances were found, but none could be removed. Check the logs.'
             else
               'No orphan WhatsApp instances found.'
             end
    redirect_to super_admin_ai_packages_path, notice: notice
  end

  private

  def super_admin_usage_date_range
    start_raw = params[:start_date].to_s.strip
    end_raw = params[:end_date].to_s.strip
    return {} if start_raw.blank? && end_raw.blank?

    start_on = parse_super_admin_usage_date(start_raw)
    end_on = parse_super_admin_usage_date(end_raw)
    if start_on.nil? || end_on.nil? || start_on > end_on
      render json: { error: 'Invalid date range. Enter a valid start and end date.' }, status: :unprocessable_entity
      return nil
    end
    { start_date: start_on, end_date: end_on }
  end

  def parse_super_admin_usage_date(value)
    return nil if value.blank?

    Date.iso8601(value)
  rescue ArgumentError
    nil
  end

  def real_usage_report
    @real_usage_report ||= Ai::UsageCostReport.new(month: params[:real_month])
  end
  helper_method :real_usage_report

  def build_calculator(source)
    models = (source.respond_to?(:to_unsafe_h) ? source.to_unsafe_h : source.to_h).stringify_keys.slice(*Ai::CostCalculator::MODEL_ROLES.map do |r|
      "#{r}_model"
    end)
    pricing = Ai::ModelPricing.resolve(Ai::CostCalculator::MODEL_ROLES.index_with { |r| models["#{r}_model"] })
    Ai::CostCalculator.new(source, pricing: pricing)
  end

  def calculator_source(scenario)
    return Ai::CostCalculator.from_saved(scenario.inputs) if scenario

    calc = plain_hash(params.fetch(:calc, {}))
    package = AiToolsAiPackage.find_by(id: params[:package_id]) if params[:package_id].present? && (params[:calc].blank? || params[:load] == '1')
    return calc unless package

    package_params = Ai::CostPackageMapping.calculator_params(package)
    params[:load] == '1' ? calc.merge(package_params) : package_params
  end

  def plain_hash(value)
    value.respond_to?(:to_unsafe_h) ? value.to_unsafe_h : value.to_h
  end

  def package_values_for(scenario)
    return Ai::PackageSettings.defaults.merge(scenario.inputs['pkg'].to_h) if scenario&.inputs&.key?('pkg')
    return Ai::PackageSettings.defaults.merge(pkg_params) if params[:pkg].present? && params[:load] != '1'

    package = AiToolsAiPackage.find_by(id: params[:package_id]) if params[:package_id].present?
    package ? package.values : Ai::PackageSettings.defaults
  end

  def pkg_params
    params.fetch(:pkg, {}).to_unsafe_h
  end

  def real_usage_source(source)
    account_id = params[:real_account].to_i
    row = (real_usage_report.rows.find { |r| r.account_id == account_id } if account_id.positive?) || real_usage_report.totals
    Ai::CostCalculator.with_real_usage(source, row, peak: params[:real_basis] == 'peak')
  end

  def gap_spend(account_id)
    scope = AiToolsAiUnansweredQuery.where(account_id: account_id)
    { analysis_cost_usd: scope.sum(:analysis_cost_usd).to_f, analyses_count: scope.where.not(analysed_at: nil).count,
      credits_charged: scope.sum(:fix_credits_charged).to_i, currency: SystemCurrency.client_payload }
  end

  def filtered_rows(rows)
    filter_by_alert(filter_by_mode(filter_by_name(rows)))
  end

  def filter_by_name(rows)
    return rows if @filters[:q].blank?

    rows.select { |row| row.account.name.to_s.downcase.include?(@filters[:q].downcase) }
  end

  def filter_by_mode(rows)
    return rows if @filters[:mode].blank?

    rows.select { |row| row.mode == @filters[:mode] }
  end

  def filter_by_alert(rows)
    return rows if @filters[:alert].blank?

    rows.select { |row| row.alert_codes.map(&:to_s).include?(@filters[:alert]) }
  end

  # Vectors from a different embedding model/provider are not comparable, so rebuild them.
  def package_info(account_id)
    package = AiTools::PackageCatalog.package_for(account_id)
    diff = package ? AiTools::PackageCatalog.diff(package, account_id) : []
    { package: package, label: package && diff.empty? ? package.name : AiTools::PackageCatalog::CUSTOMIZE,
      differs: diff.first(8).map do |field, expected, actual|
        "#{field.label}: #{Ai::PackageSettings.display(field, actual).presence || '-'} -> #{Ai::PackageSettings.display(field, expected).presence || '-'}"
      end }
  end

  def usage_report_csv
    require 'csv'
    code = SystemCurrency.code
    rate = SystemCurrency.usd_rate
    money = ->(usd) { usd && (usd.to_f * rate).round(6) }
    cost_headers = ['Reply LLM cost', 'Rerank/expansion cost', 'RAG index cost', 'Gap analysis cost', 'Gap tests cost',
                    'Reply suggestion cost', 'Vision image cost', 'AI playground cost', 'Spoke AI generate cost', 'Total cost']
    scenarios = %i[min avg max]
    CSV.generate do |csv|
      csv << ['Account ID', 'Account', 'Replies', 'Credits charged', 'Action credits', 'Gap suggest credits', 'Gap approve credits', 'Gap test credits', 'Spoke AI credits', 'Playground credits', 'LLM calls', 'Input tokens', 'Output tokens',
              *cost_headers.map { |h| "#{h} #{code}" },
              'Package credits', "Package total cost min #{code}", "Package total cost avg #{code}", "Package total cost max #{code}"]
      (@report.rows + [@report.totals]).each do |r|
        csv << [r.account_id, r.account_name, r.replies, r.credits, r.action_credits_total, r.gap_suggest_credits, r.gap_approve_credits,
                r.gap_test_credits, r.spoke_credits, r.playground_credits, r.llm_calls, r.input_tokens, r.output_tokens,
                *[r.reply_cost, r.rerank_cost, r.rag_cost, r.gap_cost, r.gap_test_cost, r.reply_suggestion_cost, r.vision_cost,
                  r.playground_cost, r.spoke_cost, r.total_cost].map(&money),
                r.package_unlimited ? 'unlimited' : r.package_credits,
                *scenarios.map { |sc| money.call(r.package_total_cost(sc)) }]
      end
    end
  end
end
