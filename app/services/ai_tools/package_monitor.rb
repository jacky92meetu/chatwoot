module AiTools
  # Read-only aggregation for the Super Admin AI Management page. Alerts are
  # rendered in-page only; this service deliberately does not send email.
  class PackageMonitor
    ALERT_PRECEDENCE = %i[
      suspended package_expired credit_exhausted ai_limit_reached rag_paused
      credit_low expiring_soon not_configured
    ].freeze
    ALERT_LABELS = {
      suspended: 'Account suspended',
      package_expired: 'Credits expired',
      credit_exhausted: 'No credits remaining',
      ai_limit_reached: 'AI credit limit reached',
      rag_paused: 'RAG re-index paused',
      credit_low: 'Credits running low',
      expiring_soon: 'Expires or resets soon',
      not_configured: 'Package not configured'
    }.freeze

    Row = Struct.new(
      :account, :mode, :ai_quota, :rag_quota, :limits, :alert_codes, :last_renewal,
      :expires_at, :package_snapshot, :credit_top_up_amount, :credit_manual_target, :ai_enabled,
      keyword_init: true
    ) do
      def ai_enabled?
        ai_enabled != false
      end

      def alerts
        alert_codes.map { |code| ALERT_LABELS.fetch(code, code.to_s) }
      end

      def primary_alert
        alerts.first
      end

      def credit_mode?
        mode == AiTools::AiQuota::MODE_CREDIT
      end

      def cycle_mode?
        mode == AiTools::AiQuota::MODE_CYCLE
      end

      # Credits charged for knowledge gap fixes in the current cycle period (month-to-date in credit mode).
      def gap_fix_credits_used
        AiToolsAiUnansweredQuery.where(account_id: account.id, analysed_at: usage_since..).sum(:fix_credits_charged).to_i
      end

      def action_credit_breakdown
        @action_credit_breakdown ||= AiToolsAiActionCharge.where(account_id: account.id, created_at: usage_since..)
                                                      .group(:action).sum(:credits).transform_keys(&:to_s)
      end

      # Per-click charges other than gap approval (which is already included in gap_fix_credits_used).
      def action_credits_used
        action_credit_breakdown.except('gap_approve').values.sum(&:to_i)
      end

      def spoke_credits_used
        action_credit_breakdown['spoke_describe'].to_i
      end

      def playground_credits_used
        action_credit_breakdown['playground'].to_i
      end

      def gap_suggest_credits_used
        action_credit_breakdown['gap_suggest'].to_i
      end

      def gap_test_credits_used
        action_credit_breakdown['gap_faq_test'].to_i + action_credit_breakdown['gap_draft_test'].to_i
      end

      # Credits charged for AI replies in the current cycle period. Credit mode keeps no per-period counter.
      def reply_credits_used
        [ai_quota[:used].to_i - gap_fix_credits_used - action_credits_used, 0].max
      end

      def usage_since
        ai_quota[:period_start].present? ? Time.zone.parse(ai_quota[:period_start]) : Time.current.beginning_of_month
      end

      # Every LLM call of the current cycle (month-to-date in credit mode). Each call is logged here exactly once.
      def llm_usage
        @llm_usage ||= begin
          calls, input, output, cost = AiToolsAiLlmUsage.where(account_id: account.id, created_at: usage_since..).pick(
            Arel.sql('COUNT(*)'), Arel.sql('COALESCE(SUM(input_tokens), 0)'),
            Arel.sql('COALESCE(SUM(output_tokens), 0)'), Arel.sql('COALESCE(SUM(cost_usd), 0)')
          )
          { calls: calls, input_tokens: input.to_i, output_tokens: output.to_i, cost_usd: cost.to_f.round(8) }
        end
      end

      def credit_renewal_balance
        return credit_manual_target.to_i if credit_manual_target

        ai_quota[:remaining].to_i + credit_top_up_amount.to_i
      end

      def credit_renewal_mode
        credit_manual_target ? 'set' : 'add'
      end

      def renewable?
        if cycle_mode?
          ai_quota[:period_start].present?
        else
          credit_manual_target ? credit_manual_target.to_i.positive? : credit_top_up_amount.to_i.positive?
        end
      end

      def as_json(*)
        {
          account_id: account.id,
          account_name: account.name,
          account_status: account.status,
          ai_enabled: ai_enabled?,
          mode: mode,
          ai_quota: ai_quota,
          rag_quota: rag_quota,
          llm_usage: llm_usage,
          alerts: alert_codes,
          expires_at: expires_at,
          last_renewal: last_renewal&.as_json(only: %i[id mode reason ai_used_before rag_used_before credits_before
                                                       top_up_amount credits_after renewed_at]),
          credit_top_up_amount: credit_top_up_amount,
          credit_manual_target: credit_manual_target,
          credit_renewal_mode: credit_renewal_mode,
          credit_renewal_balance: credit_renewal_balance,
          gap_fix_credits_used: gap_fix_credits_used,
          action_credits_used: action_credits_used,
          reply_credits_used: reply_credits_used,
          spoke_credits_used: spoke_credits_used,
          playground_credits_used: playground_credits_used,
          gap_suggest_credits_used: gap_suggest_credits_used,
          gap_test_credits_used: gap_test_credits_used
        }
      end
    end

    def initialize(accounts = Account.order(:name, :id))
      @accounts = accounts
    end

    attr_reader :accounts

    def rows
      @rows ||= accounts.map { |account| row_for(account) }
    end

    def summary
      {
        accounts: rows.size,
        suspended: count_alert(:suspended),
        ai_limit_reached: count_alert(:ai_limit_reached),
        rag_paused: count_alert(:rag_paused),
        credit_low: count_alert(:credit_low),
        expiring_soon: count_alert(:expiring_soon),
        renewals: AiToolsAiPackageRenewal.where(account_id: accounts.select(:id)).count
      }
    end

    private

    def count_alert(code)
      rows.count { |row| row.alert_codes.include?(code) }
    end

    def row_for(account)
      ai = AiTools::AiQuota.status(account.id)
      rag = AiTools::RagReindexQuota.status(account.id)
      mode = ai[:mode] || AiTools::AiQuota::MODE_CYCLE
      expires_at = ai[:expires_at].presence || ai[:reset_at].presence || rag[:period_end].presence
      codes = alert_codes(account, ai, rag, expires_at)
      Row.new(
        account: account,
        mode: mode,
        ai_quota: ai,
        rag_quota: rag,
        limits: AiTools::Limits.status(account.id),
        alert_codes: codes,
        last_renewal: AiToolsAiPackageRenewal.latest_for(account.id),
        expires_at: expires_at,
        package_snapshot: AiTools::Limits.setting_values(account.id),
        credit_top_up_amount: credit_top_up_amount(account.id),
        credit_manual_target: credit_manual_target(account.id),
        ai_enabled: Ai::Availability.enabled?(account.id)
      )
    end

    def last_credit_source(account_id)
      manual_set = AiToolsAiCreditTransaction.where(account_id: account_id, reason: 'manual_set')
                                         .order(created_at: :desc, id: :desc).first
      grant = AiToolsAiCreditTransaction.where(account_id: account_id, reason: 'grant')
                                    .where('delta > 0')
                                    .order(created_at: :desc, id: :desc).first
      return manual_set if manual_set && (!grant || manual_set.created_at >= grant.created_at)

      grant
    end

    def credit_top_up_amount(account_id)
      source = last_credit_source(account_id)
      return 0 unless source

      source.reason == 'manual_set' ? source.target_balance.to_i : source.delta.to_i
    end

    def credit_manual_target(account_id)
      source = last_credit_source(account_id)
      source&.reason == 'manual_set' ? source.target_balance.to_i : nil
    end

    def alert_codes(account, ai_quota, rag_quota, expires_at)
      codes = base_alerts(account, ai_quota) + quota_alerts(ai_quota, rag_quota)
      codes << :expiring_soon if expiring_soon?(expires_at)
      sort_alerts(codes)
    end

    def base_alerts(account, ai_quota)
      codes = []
      codes << :suspended if account.suspended?
      codes << :not_configured unless ai_quota[:enabled]
      codes << :package_expired if package_expired?(ai_quota)
      codes
    end

    def quota_alerts(ai_quota, rag_quota)
      codes = []
      codes << :credit_exhausted if credit_exhausted?(ai_quota)
      codes << :ai_limit_reached if cycle_limit_reached?(ai_quota)
      codes << :rag_paused if rag_paused?(rag_quota)
      codes << :credit_low if low_credit?(ai_quota)
      codes
    end

    def credit_exhausted?(quota)
      quota[:mode] == AiTools::AiQuota::MODE_CREDIT && quota[:remaining].to_i <= 0
    end

    def cycle_limit_reached?(quota)
      quota[:mode] != AiTools::AiQuota::MODE_CREDIT && quota[:limit].present? && quota[:remaining].to_i <= 0
    end

    def sort_alerts(codes)
      codes.uniq.sort_by { |code| ALERT_PRECEDENCE.index(code) || ALERT_PRECEDENCE.length }
    end

    def package_expired?(quota)
      return false unless quota[:mode] == AiTools::AiQuota::MODE_CREDIT

      expiry = parse_time(quota[:expires_at])
      expiry.present? && expiry <= Time.current
    end

    def rag_paused?(quota)
      quota[:paused].present?
    end

    def low_credit?(quota)
      return false unless quota[:mode] == AiTools::AiQuota::MODE_CREDIT

      remaining = quota[:remaining].to_i
      remaining.positive? && remaining <= AiTools::AiQuota::LOW_CREDIT_THRESHOLD
    end

    def expiring_soon?(value)
      time = parse_time(value)
      time.present? && time > Time.current && time <= 7.days.from_now
    end

    def parse_time(value)
      value && Time.zone.parse(value.to_s)
    rescue ArgumentError
      nil
    end
  end
end
