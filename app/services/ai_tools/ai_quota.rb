module AiTools
  # Mode-aware AI credit quota: calendar/billing-cycle counter or prepaid credits.
  class AiQuota
    MODE_CYCLE = 'cycle'.freeze
    MODE_CREDIT = 'credit'.freeze
    LOW_CREDIT_THRESHOLD = 10
    BROADCAST_THROTTLE = 10
    DEFAULT_EXHAUSTED_MESSAGE = 'Our AI assistant has run out of credits. A team member will follow up shortly.'.freeze
    DEFAULT_LIMIT_MESSAGE = 'Our AI assistant has reached its monthly AI credit limit. A team member will follow up shortly.'.freeze

    class << self
      def status(account_id)
        config = config_for(account_id)
        return disabled_status(config) unless enabled?(account_id)

        config[:mode] == MODE_CREDIT ? credit_status(account_id) : cycle_status(account_id, config)
      end

      def available?(account_id)
        return false unless enabled?(account_id)

        config = config_for(account_id)
        return balance_for_after_expiry(account_id).positive? if config[:mode] == MODE_CREDIT

        limit = config[:limit]
        return true if limit.nil?

        cycle_used(account_id, config[:period]) < limit
      end

      def consume!(account_id, reference: nil, amount: 1, reason: 'usage')
        config = config_for(account_id)
        return { ok: true, mode: config[:mode], remaining: nil, unlimited: true } unless enabled?(account_id)

        amount = normalized_amount(amount)
        reason = normalized_reason(reason)
        if config[:mode] == MODE_CREDIT
          consume_credit(account_id, reference, amount, reason)
        else
          consume_cycle(account_id, config, amount, reference: reference, reason: reason)
        end
      rescue StandardError => e
        Rails.logger.warn("[AiTools::AiQuota] consume failed: #{e.class}: #{e.message}")
        { ok: false, mode: config&.[](:mode) || MODE_CYCLE, remaining: 0 }
      end

      def add_credits!(account_id, amount:, actor_id: nil, expires_in_days: nil, expires_at: nil, note: nil)
        amount = amount.to_i
        raise ArgumentError, 'Amount must be positive' unless amount.positive?

        expiry_days = expires_in_days.nil? ? config_for(account_id)[:expiry_days] : positive_integer(expires_in_days)
        balance = nil
        expire_account!(account_id)
        ActiveRecord::Base.transaction do
          account = locked_credit_account!(account_id)
          lot = apply_credit_delta!(account, amount, expires_in_days: expiry_days, expires_at: expires_at)
          AiToolsAiCreditTransaction.create!(account_id: account_id, delta: amount, balance_after: account.balance,
                                         reason: 'grant', lot_id: lot&.id, actor_id: actor_id, note: note)
          balance = account.balance
        end
        broadcast(account_id, force: true)
        resume_paused_rag_runs!(account_id) if balance.positive?
        balance
      end

      # Manually adjust the balance by a signed delta. Unlike add_credits!, this
      # can create a negative balance; credit lots themselves never go negative.
      def adjust_credits!(account_id, delta:, actor_id: nil, note: nil, reason: 'manual_adjustment',
                          target_balance: nil)
        delta = delta.to_i
        balance = nil
        expire_account!(account_id)
        ActiveRecord::Base.transaction do
          account = locked_credit_account!(account_id)
          apply_credit_delta!(account, delta)
          AiToolsAiCreditTransaction.create!(
            account_id: account_id, delta: delta, balance_after: account.balance,
            reason: reason, actor_id: actor_id, note: note, target_balance: target_balance
          )
          balance = account.balance
        end
        broadcast(account_id, force: true)
        resume_paused_rag_runs!(account_id) if balance.positive?
        balance
      end

      # Sets the balance to an exact target, including zero or a negative debt.
      def set_credits!(account_id, target:, actor_id: nil, note: nil, expires_at: nil)
        raise ArgumentError, 'Target balance is required' if target.nil? || target.to_s.strip.empty?

        target = target.to_i
        balance = nil
        expire_account!(account_id)
        ActiveRecord::Base.transaction do
          account = locked_credit_account!(account_id)
          delta = target - account.balance
          apply_credit_delta!(account, delta, expires_at: expires_at)
          AiToolsAiCreditTransaction.create!(
            account_id: account_id, delta: delta, balance_after: account.balance,
            reason: 'manual_set', actor_id: actor_id, note: note, target_balance: target
          )
          balance = account.balance
        end
        broadcast(account_id, force: true)
        resume_paused_rag_runs!(account_id) if balance.positive?
        balance
      end

      def expire_due!
        AiToolsAiCreditLot.where('remaining > 0').where('expires_at <= ?', Time.current)
                      .distinct.pluck(:account_id).each do |account_id|
          expired = expire_account!(account_id)
          broadcast(account_id, force: true) if expired.positive?
        end
      end

      def expire_account!(account_id)
        expired = 0
        ActiveRecord::Base.transaction do
          lots = AiToolsAiCreditLot.where(account_id: account_id).where('remaining > 0')
                               .where('expires_at <= ?', Time.current).lock('FOR UPDATE SKIP LOCKED').to_a
          next if lots.empty?

          account = AiToolsAiCreditAccount.lock.find_by(account_id: account_id)
          next unless account

          lots.each do |lot|
            expired += lot.remaining
            lot.update!(remaining: 0)
          end
          balance = account.balance.positive? ? [account.balance - expired, 0].max : account.balance
          delta = balance - account.balance
          next if delta.zero?

          account.update!(balance: balance)
          AiToolsAiCreditTransaction.create!(account_id: account_id, delta: delta, balance_after: balance,
                                         reason: 'expiry', note: "Expired #{expired} credits")
        end
        expired
      end

      def cycle_used_for(account_id)
        config = config_for(account_id)
        cycle_used(account_id, config[:period])
      end

      def exhausted_message(account_id, question)
        mode = nil
        mode = config_for(account_id)[:mode]
        cfg = Ai::HubConfig.load(account_id)
        key = mode == MODE_CREDIT ? 'creditExhausted' : 'handoff'
        message = pick_message(cfg[:messages][key], question)
        message.presence || default_exhausted_message(mode)
      rescue StandardError => e
        Rails.logger.warn("[AiTools::AiQuota] exhausted message failed: #{e.class}: #{e.message}")
        default_exhausted_message(mode)
      end

      def mode_for(account_id)
        config_for(account_id)[:mode]
      end

      def notify_status(account_id, force: false)
        broadcast(account_id, force: force)
      end

      def active?(account_id)
        enabled?(account_id)
      end

      private

      def disabled_status(config)
        { enabled: false, mode: config[:mode], unlimited: true, limit: nil, used: nil, remaining: nil,
          reset_at: nil, expires_at: nil, low: false, exhausted: false }
      end

      def cycle_status(account_id, config)
        used = cycle_used(account_id, config[:period])
        limit = config[:limit]
        remaining = limit ? [limit - used, 0].max : nil
        {
          enabled: true, mode: MODE_CYCLE, unlimited: limit.nil?, limit: limit, used: used, remaining: remaining,
          reset_at: config[:period][1].iso8601, period_start: config[:period][0].iso8601,
          period_end: config[:period][1].iso8601, expires_at: nil,
          low: limit.present? && remaining.positive? && remaining < limit && remaining <= [limit * 0.2, 1].max,
          exhausted: limit.present? && remaining <= 0
        }
      end

      def credit_status(account_id)
        expire_account!(account_id)
        balance = balance_for(account_id)
        next_expiry = AiToolsAiCreditLot.where(account_id: account_id).where('remaining > 0')
                                    .where.not(expires_at: nil).minimum(:expires_at)
        {
          enabled: true, mode: MODE_CREDIT, unlimited: false, limit: nil, used: nil, remaining: balance,
          balance: balance, negative: balance.negative?, debt: [-balance, 0].max,
          reset_at: nil, expires_at: next_expiry&.iso8601,
          low: balance.positive? && balance <= LOW_CREDIT_THRESHOLD, exhausted: balance <= 0
        }
      end

      def enabled?(account_id)
        AiToolsTenantRoute.exists?(account_id: account_id, is_active: true)
      end

      def balance_for(account_id)
        AiToolsAiCreditAccount.find_by(account_id: account_id)&.balance.to_i
      end

      def balance_for_after_expiry(account_id)
        expire_account!(account_id)
        balance_for(account_id)
      end

      def config_for(account_id)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: 'package_limit')
        values = row && (row.value.presence || row.default_value)
        raw = values.is_a?(Hash) && values['value'].is_a?(Hash) ? values['value'] : {}
        {
          mode: raw['ai_quota_mode'].to_s == MODE_CREDIT ? MODE_CREDIT : MODE_CYCLE,
          limit: positive_integer(raw['ai_replies_month']),
          expiry_days: positive_integer(raw['credit_expiry_days']),
          period: period_for(raw)
        }
      end

      def period_range(account_id)
        config_for(account_id)[:period]
      end
      public :period_range

      def period_for(raw)
        zone = ActiveSupport::TimeZone[raw['billing_timezone'].to_s] || ActiveSupport::TimeZone['UTC']
        explicit = explicit_period_for(zone, raw)
        return explicit if explicit

        anchor = parse_anchor_date(raw['billing_cycle_anchor_on'])
        return anchored_period_for(zone, anchor) if anchor

        day = raw['billing_cycle_day'].to_i.clamp(1, 28)
        now = Time.current.in_time_zone(zone)
        start = boundary(zone, now.year, now.month, day)
        start -= 1.month if start > now
        following = start + 1.month
        finish = boundary(zone, following.year, following.month, day)
        [start.utc, finish.utc]
      end

      def parse_anchor_date(value)
        raw = value.to_s.strip
        return nil if raw.blank?

        Date.iso8601(raw)
      rescue ArgumentError
        nil
      end

      def explicit_period_for(zone, raw)
        start_on = parse_anchor_date(raw['billing_period_start_on'])
        end_on = parse_anchor_date(raw['billing_period_end_on'])
        return nil unless start_on && end_on && end_on >= start_on

        start_at = boundary(zone, start_on.year, start_on.month, start_on.day)
        end_at = boundary(zone, end_on.year, end_on.month, end_on.day) + 1.day
        now = Time.current
        return nil unless now >= start_at && now < end_at

        [start_at.utc, end_at.utc]
      end

      def anchored_period_for(zone, anchor)
        finish = boundary(zone, anchor.year, anchor.month, anchor.day)
        previous = Date.new(anchor.year, anchor.month, 1).prev_month
        start = boundary(zone, previous.year, previous.month, anchor.day)
        while start > Time.current
          finish = start
          previous_month = finish.in_time_zone(zone).to_date.prev_month
          start = boundary(zone, previous_month.year, previous_month.month, anchor.day)
        end
        while finish <= Time.current
          start = finish
          next_month = finish.in_time_zone(zone).to_date.next_month
          finish = boundary(zone, next_month.year, next_month.month, anchor.day)
        end
        [start.utc, finish.utc]
      end

      def boundary(zone, year, month, day)
        zone.local(year, month, [day, Time.days_in_month(month, year)].min, 0, 0, 0)
      end

      def positive_integer(value)
        number = value.to_i
        number.positive? ? number : nil
      end

      def cycle_used(account_id, period)
        ensure_period_counter!(account_id, period)
        AiToolsAiUsagePeriod.where(account_id: account_id, period_start: period[0]).pick(:used).to_i
      end

      def ensure_period_counter!(account_id, period)
        existing = AiToolsAiUsagePeriod.exists?(account_id: account_id, period_start: period[0])
        cycle = AiTools::BillingCycle.sync!(account_id, period: period)
        return if existing

        count = history_count(account_id, period)
        cycle.update_columns(used: count, updated_at: Time.current) if count.positive?
      end

      def history_count(account_id, period)
        connection.select_value(sanitize('SELECT count(*) FROM ai_tools_chat_history WHERE account_id = :a ' \
                                         "AND role = 'assistant' AND created_at >= :s AND created_at < :e",
                                         a: account_id, s: period[0], e: period[1])).to_i
      end

      def consume_cycle(account_id, config, amount = 1, reference: nil, reason: 'usage')
        period = config[:period]
        limit = config[:limit]
        amount = positive_integer(amount) || 1
        reference_type, reference_id = reference_values(reference)
        cycle = AiTools::BillingCycle.current(account_id, period: period)
        ensure_period_counter!(account_id, period)
        if reference_id && AiToolsAiUsageCharge.exists?(account_id: account_id, reference_type: reference_type,
                                                    reference_id: reference_id)
          return idempotent_cycle_result(account_id, config)
        end

        result = { ok: false, mode: MODE_CYCLE, remaining: 0, limit: limit }
        ActiveRecord::Base.transaction do
          if reference_id && !record_cycle_charge!(account_id, reason, amount, reference_type, reference_id, cycle.id)
            result = idempotent_cycle_result(account_id, config)
            next
          end
          binds = { a: account_id, s: period[0], e: period[1], limit: limit, amount: amount }
          used = connection.select_value(sanitize(<<~SQL.squish, binds))
            INSERT INTO ai_tools_ai_usage_periods (account_id, period_start, period_end, used, created_at, updated_at)
            VALUES (:a, :s, :e, :amount, now(), now())
            ON CONFLICT (account_id, period_start) DO UPDATE
            SET used = ai_tools_ai_usage_periods.used + :amount, updated_at = now()
            WHERE :limit IS NULL OR ai_tools_ai_usage_periods.used + :amount <= :limit
            RETURNING used
          SQL
          if used.nil?
            raise ActiveRecord::Rollback
          else
            used = used.to_i
            result = { ok: true, mode: MODE_CYCLE, used: used, limit: limit, cycle_id: cycle.id,
                       remaining: limit ? [limit - used, 0].max : nil, unlimited: limit.nil? }
          end
        end
        broadcast(account_id) if result[:ok] && !result[:idempotent]
        result
      end

      def record_cycle_charge!(account_id, reason, amount, reference_type, reference_id, cycle_id = nil)
        binds = { a: account_id, r: reason, c: amount, t: reference_type, i: reference_id, cy: cycle_id }
        inserted = connection.select_value(sanitize(<<~SQL.squish, binds))
          INSERT INTO ai_tools_ai_usage_charges (account_id, reason, credits, reference_type, reference_id, cycle_id, created_at)
          VALUES (:a, :r, :c, :t, :i, :cy, now())
          ON CONFLICT (account_id, reference_type, reference_id) WHERE reference_id IS NOT NULL
          DO NOTHING
          RETURNING id
        SQL
        inserted.present?
      end

      def idempotent_cycle_result(account_id, config)
        used = cycle_used_for(account_id)
        limit = config[:limit]
        { ok: true, mode: MODE_CYCLE, used: used, limit: limit, idempotent: true,
          cycle_id: AiTools::BillingCycle.current_id(account_id, period: config[:period]),
          remaining: limit ? [limit - used, 0].max : nil, unlimited: limit.nil? }
      end

      def recalculate_cycle_used!(account_id)
        config = config_for(account_id)
        period = config[:period]
        ensure_period_counter!(account_id, period)
        range = period[0]...period[1]
        replies = history_count(account_id, period)
        rag = AiToolsRagReindexUsage.where(account_id: account_id, created_at: range).sum(:credits_charged).to_i
        gap = AiToolsAiUnansweredQuery.where(account_id: account_id, analysed_at: range).sum(:fix_credits_charged).to_i
        actions = AiToolsAiActionCharge.where(account_id: account_id, created_at: range)
                                  .where.not(action: 'gap_approve').sum(:credits).to_i
        used = replies + rag + gap + actions
        execute('UPDATE ai_tools_ai_usage_periods SET used = :u, updated_at = now() WHERE account_id = :a AND period_start = :s',
                a: account_id, s: period[0], u: used)
        broadcast(account_id, force: true)
        used
      end
      public :recalculate_cycle_used!

      def consume_credit(account_id, reference, amount, reason)
        expire_account!(account_id)
        reference_type, reference_id = reference_values(reference)
        existing = existing_credit_usage(account_id, reference_type, reference_id)
        return existing if existing

        result = { ok: false, mode: MODE_CREDIT, remaining: balance_for(account_id) }
        ActiveRecord::Base.transaction do
          account = AiToolsAiCreditAccount.lock.find_by(account_id: account_id)
          next if account.nil? || account.balance < amount

          result = deduct_credit_lots!(account, account_id, amount, [reference_type, reference_id], reason) || result
        end
        broadcast(account_id) if result[:ok]
        result
      end

      def deduct_credit_lots!(account, account_id, amount, reference, reason)
        reference_type, reference_id = reference
        lots = claimable_lots(account_id)
        return nil if lots.sum(&:remaining) < amount

        deduct_lots!(lots, amount)
        account.update!(balance: account.balance - amount)
        AiToolsAiCreditTransaction.create!(account_id: account_id, delta: -amount, balance_after: account.balance,
                                       reason: reason.to_s, lot_id: lots.last&.id,
                                       reference_type: reference_type, reference_id: reference_id)
        { ok: true, mode: MODE_CREDIT, remaining: account.balance }
      end

      def deduct_lots!(lots, amount)
        remaining = amount
        lots.each do |lot|
          take = [lot.remaining, remaining].min
          lot.update!(remaining: lot.remaining - take)
          remaining -= take
          break if remaining.zero?
        end
      end

      def apply_credit_delta!(account, delta, expires_in_days: nil, expires_at: nil)
        previous_balance = account.balance
        if delta.negative?
          lots = claimable_lots(account.account_id)
          deduct_lots!(lots, -delta)
        end
        account.update!(balance: previous_balance + delta)
        return nil unless delta.positive?

        lot_amount = [account.balance, 0].max - [previous_balance, 0].max
        return nil unless lot_amount.positive?

        AiToolsAiCreditLot.create!(
          account_id: account.account_id,
          amount: lot_amount,
          remaining: lot_amount,
          expires_at: expires_at || (expires_in_days ? Time.current + expires_in_days.days : nil)
        )
      end

      def resume_paused_rag_runs!(account_id)
        AiToolsRagRun.paused.where(account_id: account_id).find_each do |run|
          next unless available?(account_id)

          Ai::RagIndexJob.perform_later(account_id, run.id)
        end
      rescue StandardError => e
        Rails.logger.warn("[AiTools::AiQuota] could not resume paused RAG runs: #{e.class}: #{e.message}")
      end

      def normalized_amount(value)
        positive_integer(value) || 1
      end

      def normalized_reason(value)
        value.to_s.presence || 'usage'
      end

      def existing_credit_usage(account_id, reference_type, reference_id)
        return unless reference_id && AiToolsAiCreditTransaction.exists?(account_id: account_id,
                                                                     reference_type: reference_type,
                                                                     reference_id: reference_id)

        { ok: true, mode: MODE_CREDIT, remaining: balance_for(account_id), idempotent: true }
      end

      def claimable_lots(account_id)
        AiToolsAiCreditLot.where(account_id: account_id).where('remaining > 0')
                      .where('expires_at IS NULL OR expires_at > ?', Time.current)
                      .order(Arel.sql('expires_at ASC NULLS LAST'), :created_at)
                      .lock('FOR UPDATE SKIP LOCKED').to_a
      end

      def reference_values(reference)
        data = reference.to_h.symbolize_keys
        [data[:type], data[:id]]
      end

      def locked_credit_account!(account_id)
        account = AiToolsAiCreditAccount.lock.find_by(account_id: account_id)
        return account if account

        AiToolsAiCreditAccount.create!(account_id: account_id, balance: 0)
        AiToolsAiCreditAccount.lock.find_by!(account_id: account_id)
      rescue ActiveRecord::RecordNotUnique
        AiToolsAiCreditAccount.lock.find_by!(account_id: account_id)
      end

      def broadcast(account_id, force: false)
        return unless force || Redis::Alfred.set("ai-quota-broadcast:#{account_id}", 1, nx: true, ex: BROADCAST_THROTTLE)

        Rails.configuration.dispatcher.dispatch(
          Events::Types::AI_QUOTA_UPDATED,
          Time.zone.now,
          account_id: account_id,
          ai_quota: status(account_id),
          rag_reindex_quota: AiTools::RagReindexQuota.status(account_id)
        )
      rescue StandardError => e
        Rails.logger.warn("[AiTools::AiQuota] broadcast failed: #{e.class}: #{e.message}")
      end

      def pick_message(message, question)
        return message if message.is_a?(String)
        return '' unless message.is_a?(Hash)

        message[language_for(question)] || message['en'] || message['fallback'].to_s
      end

      def language_for(question)
        return 'zh' if question.to_s.match?(/[\u4e00-\u9fff]/)

        question.to_s.match?(Ai::HubRouter::MS_REGEX) ? 'ms' : 'en'
      end

      def default_exhausted_message(mode)
        mode == MODE_CREDIT ? DEFAULT_EXHAUSTED_MESSAGE : DEFAULT_LIMIT_MESSAGE
      end

      def connection
        ActiveRecord::Base.connection
      end

      def sanitize(sql, binds)
        AiToolsRagRun.sanitize_sql_array([sql, binds])
      end

      def execute(sql, binds)
        connection.execute(sanitize(sql, binds))
      end
    end
  end
end
