# Compact AI usage / credit breakdown for admin settings panels.
# Uses the current quota period (cycle accounts) or the current calendar month (credit accounts).
class Ai::UsageSummary
  ACTION_KEYS = %w[spoke_describe reply_suggestion gap_suggest gap_approve gap_faq_test gap_draft_test playground].freeze

  def self.for(account_id, include_cost: false, start_date: nil, end_date: nil)
    new(account_id, include_cost: include_cost, start_date: start_date, end_date: end_date).payload
  end

  def initialize(account_id, include_cost: false, start_date: nil, end_date: nil)
    @account_id = account_id
    @include_cost = include_cost
    @quota = AiTools::AiQuota.status(account_id)
    @custom_range = custom_range(start_date, end_date)
  end

  def payload
    summary = {
      mode: @quota[:mode],
      period_start: period_start.iso8601,
      period_end: period_end.iso8601,
      period_start_on: date_input_value(period_start),
      period_end_on: date_input_value(period_end - 1.second),
      credits_charged: total_credits,
      credit_balance: @quota[:remaining],
      credits_limit: @quota[:limit],
      credits_remaining: @quota[:remaining],
      credits_unlimited: @quota[:unlimited] == true,
      action_credits: action_credits,
      charges: Ai::ActionCharges.charges_for(@account_id),
      playground_daily: Ai::PlaygroundLimit.status(@account_id),
      reply_suggestion_daily: Ai::ReplySuggestionFeature.status(@account_id),
      gap_analysis_daily: AiToolsAiUnansweredQuery.daily_analysis_limit(@account_id),
      rag_reindex_daily: Ai::ReindexCooldown.daily_status(@account_id),
      spoke_describe_daily: Ai::SpokeDescribeFeature.status(@account_id),
      rag_next_credit: rag_quota.slice(:pending_tokens, :tokens_per_credit, :free),
      action_counts: action_counts,
      action_credits_total: action_credits.values.sum,
      gap_fix_credits: gap_fix_credits,
      rag_credits: rag_credits,
      reply_credits: reply_credits,
      features: features
    }
    # Provider cost is only ever exposed to SuperAdmin usage panels.
    return summary unless @include_cost

    summary.merge(costs: costs, currency: SystemCurrency.client_payload)
  end

  private

  def period_range
    period_start...period_end
  end

  # Inclusive calendar date for the date filter. Cycle boundaries are midnight in the billing
  # timezone; custom ranges and calendar months use the app timezone.
  def date_input_value(time)
    zone = Time.zone
    if @custom_range.nil? && @quota[:period_start].present?
      zone = ActiveSupport::TimeZone[AiTools::Limits.setting_values(@account_id)['billing_timezone'].to_s] || zone
    end
    time.in_time_zone(zone).to_date.iso8601
  end

  def action_counts
    @action_counts ||= AiToolsAiActionCharge.where(account_id: @account_id, created_at: period_range)
                                       .group(:action).count.transform_keys(&:to_s)
  end

  def features
    @features ||= {
      replies: feature_row(replies_count, reply_credits, cost: reply_cost),
      rag: feature_row(rag_tokens, rag_credits, cost: rag_cost, tokens: rag_tokens),
      gap_analysis: feature_row(gap_analysis_count, action_credits['gap_suggest'].to_i, cost: gap_analysis_cost),
      gap_approve: feature_row(gap_approve_count, gap_approve_credits),
      gap_tests: feature_row(gap_test_count, gap_test_credits, cost: gap_test_cost),
      playground: feature_row(playground_runs, action_credits['playground'].to_i, cost: playground_cost),
      spoke_describe: feature_row(spoke_run_count, action_credits['spoke_describe'].to_i, cost: spoke_cost),
      reply_suggestion: feature_row(suggest_run_count, action_credits['reply_suggestion'].to_i, cost: suggest_cost),
      vision: feature_row(vision_count, 0, cost: vision_cost)
    }
  end

  def feature_row(count, credits, cost: nil, tokens: nil)
    row = { count: count.to_i, credits: credits.to_i }
    row[:tokens] = tokens.to_i if tokens
    row[:cost_usd] = cost.to_f.round(8) if @include_cost && !cost.nil?
    row
  end

  def gap_approve_credits
    logged = action_credits['gap_approve'].to_i
    logged.positive? ? logged : gap_fix_credits
  end

  def gap_test_credits
    action_credits['gap_faq_test'].to_i + action_credits['gap_draft_test'].to_i
  end

  def gap_test_count
    action_counts['gap_faq_test'].to_i + action_counts['gap_draft_test'].to_i
  end

  def replies_count
    raw_count(<<~SQL.squish)
      SELECT count(*) FROM ai_tools_chat_history
      WHERE account_id = :account_id AND role = 'assistant'
        AND created_at >= :since AND created_at < :until
    SQL
  end

  def rag_tokens
    AiToolsRagReindexUsage.where(account_id: @account_id, created_at: period_range).sum(:input_tokens).to_i
  end

  def gap_analysis_count
    AiToolsAiUnansweredQuery.where(account_id: @account_id, analysed_at: period_range).count
  end

  def gap_approve_count
    AiToolsAiUnansweredQuery.where(account_id: @account_id, fix_approved_at: period_range).count
  end

  def vision_count
    llm_scope.where(role: 'vision').count
  end

  def raw_count(sql)
    binds = { account_id: @account_id, since: period_start, until: period_end }
    ActiveRecord::Base.connection.select_value(ActiveRecord::Base.sanitize_sql([sql, binds])).to_i
  end

  def custom_range(start_date, end_date)
    start_on = parse_date(start_date)
    end_on = parse_date(end_date)
    return unless start_on && end_on && start_on <= end_on

    zone = Time.zone
    [zone.local(start_on.year, start_on.month, start_on.day), zone.local(end_on.year, end_on.month, end_on.day) + 1.day]
  end

  def parse_date(value)
    return nil if value.blank?

    Date.iso8601(value.to_s)
  rescue ArgumentError
    nil
  end

  def period_start
    @period_start ||= if @custom_range
                        @custom_range.first
                      elsif @quota[:period_start].present?
                        Time.zone.parse(@quota[:period_start])
                      else
                        Time.current.beginning_of_month
                      end
  end

  def period_end
    @period_end ||= if @custom_range
                      @custom_range.last
                    elsif @quota[:period_end].present?
                      Time.zone.parse(@quota[:period_end])
                    else
                      period_start.end_of_month
                    end
  end

  def action_credits
    @action_credits ||= AiToolsAiActionCharge.where(account_id: @account_id, created_at: period_range)
                                         .group(:action).sum(:credits)
                                         .transform_keys(&:to_s)
                                         .slice(*ACTION_KEYS)
  end

  def gap_fix_credits
    @gap_fix_credits ||= AiToolsAiUnansweredQuery.where(account_id: @account_id, analysed_at: period_range)
                                             .sum(:fix_credits_charged).to_i
  end

  def rag_credits
    return @rag_credits if defined?(@rag_credits)

    @rag_credits = if @quota[:mode] == AiTools::AiQuota::MODE_CREDIT
                     AiToolsAiCreditTransaction.where(account_id: @account_id, reason: 'rag_reindex',
                                                  created_at: period_range).sum(:delta).abs
                   elsif @custom_range
                     AiToolsRagReindexUsage.where(account_id: @account_id, created_at: period_range).sum(:credits_charged).to_i
                   else
                     rag_quota[:credits_used].to_i
                   end
  end

  def rag_quota
    @rag_quota ||= AiTools::RagReindexQuota.status(@account_id)
  end

  def total_credits
    @total_credits ||= if @quota[:mode] == AiTools::AiQuota::MODE_CREDIT
                         AiToolsAiCreditTransaction.where(account_id: @account_id,
                                                      reason: %w[usage rag_reindex knowledge_gap_fix ai_action_charge],
                                                      created_at: period_range).sum(:delta).abs
                       elsif @custom_range
                         replies_count + rag_credits + gap_fix_credits + action_credits.except('gap_approve').values.sum
                       else
                         @quota[:used].to_i
                       end
  end

  def reply_credits
    known_actions = action_credits.values.sum
    extra_gap = [gap_fix_credits - action_credits['gap_approve'].to_i, 0].max
    [total_credits - known_actions - extra_gap - rag_credits, 0].max
  end

  def costs
    @costs ||= {
      reply: reply_cost,
      rag: rag_cost,
      gap_analysis: gap_analysis_cost,
      gap_tests: gap_test_cost,
      vision: vision_cost,
      playground: playground_cost,
      playground_runs: playground_runs,
      spoke_describe: spoke_cost,
      spoke_runs: spoke_run_count,
      reply_suggestion: suggest_cost,
      reply_suggestion_runs: suggest_run_count
    }
  end

  def llm_scope
    AiToolsAiLlmUsage.where(account_id: @account_id, created_at: period_range)
  end

  def reply_cost
    llm_scope.where("COALESCE(role, '') NOT IN ('embedding', 'gap', 'vision')")
             .where("COALESCE(source, '') NOT IN ('playground', 'spoke_describe', 'reply_suggestion', 'gap_faq_test', 'gap_draft_test')")
             .sum(:cost_usd).to_f
  end

  def rag_cost
    AiToolsRagReindexUsage.where(account_id: @account_id, created_at: period_range)
                      .sum(:provider_cost_usd).to_f
  end

  def gap_analysis_cost
    AiToolsAiUnansweredQuery.where(account_id: @account_id, analysed_at: period_range)
                        .sum(:analysis_cost_usd).to_f
  end

  def gap_test_cost
    llm_scope.where(source: %w[gap_faq_test gap_draft_test]).sum(:cost_usd).to_f
  end

  def vision_cost
    llm_scope.where(role: 'vision').sum(:cost_usd).to_f
  end

  def playground_cost
    AiToolsAiPlaygroundRun.where(account_id: @account_id, created_at: period_range).sum(:cost_usd).to_f
  end

  def playground_runs
    AiToolsAiPlaygroundRun.where(account_id: @account_id, created_at: period_range).count
  end

  def spoke_cost
    llm_scope.where(source: 'spoke_describe').sum(:cost_usd).to_f
  end

  def suggest_cost
    llm_scope.where(source: 'reply_suggestion').sum(:cost_usd).to_f
  end

  def suggest_run_count
    llm_scope.where(source: 'reply_suggestion', kind: 'chat').count
  end

  def spoke_run_count
    llm_scope.where(source: 'spoke_describe').count
  end
end
