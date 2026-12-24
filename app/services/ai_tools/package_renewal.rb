module AiTools
  class PackageRenewal
    class Error < StandardError
      attr_reader :status

      def initialize(message, status: :unprocessable_entity)
        super(message)
        @status = status
      end
    end

    LOCK_TTL = 30.seconds.to_i
    IDEMPOTENCY_TTL = 60.seconds.to_i

    def initialize(account, actor: nil, renewal_date: nil)
      @account = account
      @actor = actor
      @renewal_date = parse_renewal_date(renewal_date)
    end

    def perform
      validate_renewal_date!


      lock_key = "ai_tools-ai-package-renewal:#{@account.id}"
      idempotency_key = "ai_tools-ai-package-renewal-idempotency:#{@account.id}"
      if recently_renewed?(idempotency_key)
        raise Error.new('This package was renewed recently. Please wait a minute before renewing again.', status: :conflict)
      end
      raise Error.new('A renewal is already in progress for this account.', status: :conflict) unless acquire_lock(lock_key)

      begin
        mode = AiTools::AiQuota.mode_for(@account.id)
        result = mode == AiTools::AiQuota::MODE_CREDIT ? renew_credit : renew_cycle
        mark_renewed(idempotency_key)
        result
      ensure
        release_lock(lock_key)
      end
    end

    private

    def validate_renewal_date!
      return unless @renewal_date

      mode = AiTools::AiQuota.mode_for(@account.id)
      if mode == AiTools::AiQuota::MODE_CYCLE
        raise Error, 'Renewal start date cannot be in the future.' if @renewal_date > today_in_billing_zone
      elsif @renewal_date <= today_in_billing_zone
        raise Error, 'Renewal date must be in the future.'
      end
    end

    def renew_cycle
      apply_cycle_anchor! if @renewal_date
      quota = AiTools::AiQuota.status(@account.id)
      period_start = parse_time(quota[:period_start])
      period_end = parse_time(quota[:period_end])
      raise Error, 'The account does not have an active billing cycle.' unless period_start && period_end
      AiTools::BillingCycle.sync!(@account.id, period: [period_start, period_end])

      renewal_time = Time.current
      usage_before = cycle_usage(period_start)
      renewal = ActiveRecord::Base.transaction do
        reset_cycle_usage(period_start)
        create_cycle_renewal(period_start, period_end, renewal_time, usage_before)
      end
      AiTools::AiQuota.notify_status(@account.id, force: true)
      renewal
    end

    def cycle_usage(period_start)
      {
        ai: AiToolsAiUsagePeriod.find_by(account_id: @account.id, period_start: period_start)&.used.to_i,
        rag: AiTools::RagReindexQuota.status(@account.id)[:tokens_used].to_i
      }
    end

    def reset_cycle_usage(period_start)
      period = AiToolsAiUsagePeriod.find_by(account_id: @account.id, period_start: period_start)
      period&.update!(used: 0)
      AiTools::RagReindexQuota.reset_cycle!(@account.id)
    end

    def create_cycle_renewal(period_start, period_end, renewal_time, usage_before)
      AiToolsAiPackageRenewal.create!(
        account: @account,
        actor_id: @actor&.id,
        mode: AiTools::AiQuota::MODE_CYCLE,
        reason: 'cycle_reset',
        period_start: period_start,
        period_end: period_end,
        ai_used_before: usage_before[:ai],
        rag_used_before: usage_before[:rag],
        package_snapshot: package_snapshot,
        cycle_id: AiTools::BillingCycle.current_id(@account.id),
        renewed_at: renewal_time
      )
    end

    def renew_credit
      AiTools::AiQuota.status(@account.id) # expire due lots before measuring the available balance
      credits_before = AiTools::AiQuota.status(@account.id)[:remaining].to_i
      source = last_top_up
      amount = source_amount(source)
      raise Error, 'No previous credit top-up is available to renew from.' unless amount.positive?

      renewal_time = Time.current
      reason = source.reason == 'manual_set' ? 'reset_to_manual_target' : 'early_renewal_topup'
      renewal = ActiveRecord::Base.transaction do
        credits_after = if source.reason == 'manual_set'
                          AiTools::AiQuota.set_credits!(
                            @account.id, target: amount, actor_id: @actor&.id,
                                         note: 'Renewal reset to manual target',
                                         expires_at: renewal_expires_at
                          )
                        else
                          AiTools::AiQuota.add_credits!(
                            @account.id, amount: amount, actor_id: @actor&.id,
                                         expires_in_days: credit_expiry_days, note: 'Early renewal top-up',
                                         expires_at: renewal_expires_at
                          )
                        end
        create_credit_renewal(source, amount, credits_before, credits_after, renewal_time, reason)
      end
      AiTools::AiQuota.notify_status(@account.id, force: true)
      renewal
    end

    def create_credit_renewal(source, amount, credits_before, credits_after, renewal_time, reason)
      AiToolsAiPackageRenewal.create!(
        account: @account,
        actor_id: @actor&.id,
        mode: AiTools::AiQuota::MODE_CREDIT,
        reason: reason,
        credits_before: credits_before,
        top_up_amount: amount,
        credits_after: credits_after,
        source_type: source.class.name,
        source_id: source.id,
        package_snapshot: package_snapshot,
        cycle_id: AiTools::BillingCycle.current_id(@account.id),
        renewed_at: renewal_time
      )
    end

    def last_top_up
      manual_set = AiToolsAiCreditTransaction.where(account_id: @account.id, reason: 'manual_set')
                                         .order(created_at: :desc, id: :desc).first
      grant = AiToolsAiCreditTransaction.where(account_id: @account.id, reason: 'grant')
                                    .where('delta > 0')
                                    .order(created_at: :desc, id: :desc).first
      return manual_set if manual_set && (!grant || manual_set.created_at >= grant.created_at)

      grant
    end

    def source_amount(source)
      return 0 unless source

      source.reason == 'manual_set' ? source.target_balance.to_i : source.delta.to_i
    end

    def credit_expiry_days
      value = AiTools::Limits.setting_values(@account.id)['credit_expiry_days'].to_i
      value.positive? ? value : nil
    rescue StandardError
      nil
    end

    def package_snapshot
      AiTools::Limits.setting_values(@account.id)
    end

    def apply_cycle_anchor!
      next_reset = @renewal_date >> 1
      period_end_on = next_reset - 1.day
      values = AiTools::Limits.setting_values(@account.id).merge(
        'billing_period_start_on' => @renewal_date.iso8601,
        'billing_period_end_on' => period_end_on.iso8601,
        'billing_cycle_anchor_on' => next_reset.iso8601
      )
      Ai::HubSettingStore.write_value!(@account.id, AiTools::Limits::SETTING_NAME, values,
                                       description: 'Per-account package limits. 0 or blank means unlimited.')
      AiTools::BillingCycle.sync!(@account.id)
    end

    def renewal_expires_at
      return nil unless @renewal_date

      billing_zone.local(@renewal_date.year, @renewal_date.month, @renewal_date.day, 23, 59, 59)
    end

    def billing_zone
      zone_name = AiTools::Limits.setting_values(@account.id)['billing_timezone'].to_s
      ActiveSupport::TimeZone[zone_name] || ActiveSupport::TimeZone['UTC']
    end

    def today_in_billing_zone
      Time.current.in_time_zone(billing_zone).to_date
    end

    def parse_renewal_date(value)
      raw = value.to_s.strip
      return nil if raw.blank?

      Date.iso8601(raw)
    rescue ArgumentError
      raise Error, 'Renewal date must be a valid date (YYYY-MM-DD).'
    end

    def parse_time(value)
      value && Time.zone.parse(value.to_s)
    rescue ArgumentError
      nil
    end

    def acquire_lock(key)
      !!Redis::Alfred.set(key, 1, nx: true, ex: LOCK_TTL)
    rescue StandardError
      false
    end

    def recently_renewed?(key)
      Redis::Alfred.get(key).present?
    rescue StandardError
      false
    end

    def mark_renewed(key)
      Redis::Alfred.set(key, 1, ex: IDEMPOTENCY_TTL)
    rescue StandardError
      nil
    end

    def release_lock(key)
      Redis::Alfred.delete(key)
    rescue StandardError
      nil
    end
  end
end
