# Per-account package quota/limit values stored in the `package_limit` hub setting.
module Ai
  class PackageLimitSettings
    NAME = AiTools::Limits::SETTING_NAME
    NUMERIC_KEYS = %w[spokes rag_sources rag_pages keyword_rules ai_replies_month
                      rag_reindex_tokens_per_credit credit_expiry_days].freeze
    ZERO_ALLOWED_KEYS = %w[rag_reindex_tokens_per_credit keyword_rules].freeze
    CYCLE_KEYS = %w[billing_cycle_day billing_timezone].freeze
    ANCHOR_KEY = 'billing_cycle_anchor_on'.freeze

    class InvalidError < StandardError; end

    class << self
      def payload(account_id)
        values = AiTools::Limits.setting_values(account_id)
        { values: values, billing_timezones: billing_timezones, credit_expires_on: credit_expires_on(account_id, values) }
      end

      def billing_timezones
        (["UTC"] + ActiveSupport::TimeZone.all.map { |zone| zone.tzinfo.name }.compact).uniq.sort
      end

      def update!(account_id, values)
        input = (values.respond_to?(:to_unsafe_h) ? values.to_unsafe_h : values.to_h).stringify_keys
        previous = AiTools::Limits.setting_values(account_id)
        merged = previous.merge(input.slice('ai_quota_mode', *CYCLE_KEYS, *NUMERIC_KEYS))
        merged.delete('rag_reindex_attempts')
        merged.delete('spoke_imports')
        merged['ai_quota_mode'] = merged['ai_quota_mode'].to_s == 'credit' ? 'credit' : 'cycle'
        NUMERIC_KEYS.each do |key|
          next unless merged.key?(key)

          raw = merged[key]
          number = raw.to_s.strip.match?(/\A\d+\z/) ? raw.to_i : -1
          raise InvalidError, "#{key} must be a whole number." if number.negative?

          keep_zero = ZERO_ALLOWED_KEYS.include?(key) && raw.to_s.strip.match?(/\A\d+\z/)
          if number.positive? || keep_zero
            merged[key] = number
          else
            merged.delete(key)
          end
        end
        normalise_cycle_settings!(merged)
        cycle_changed = effective_cycle_day(merged) != effective_cycle_day(previous) ||
                        effective_billing_timezone(merged) != effective_billing_timezone(previous)
        apply_cycle_anchor!(merged, previous, input, cycle_changed)
        credit_expiry = parse_credit_expiry(input['credit_expires_on'], merged)
        HubSettingStore.write_value!(account_id, NAME, merged,
                                     description: 'Per-account package limits. 0 or blank means unlimited.')
        update_credit_expiry!(account_id, credit_expiry, merged) if credit_expiry
        payload(account_id)
      end

      private

      def apply_cycle_anchor!(merged, previous, input, cycle_changed)
        if input.key?(ANCHOR_KEY)
          raw = input[ANCHOR_KEY].to_s.strip
          if raw == previous[ANCHOR_KEY].to_s
            merged.delete(ANCHOR_KEY) if cycle_changed
          elsif raw.empty?
            merged.delete(ANCHOR_KEY)
          else
            date = parse_date(raw) || raise(InvalidError, 'billing_cycle_anchor_on must be a valid date (YYYY-MM-DD).')
            raise InvalidError, 'billing_cycle_anchor_on must be in the future.' if date <= today_in_zone(merged)

            merged[ANCHOR_KEY] = date.iso8601
          end
        elsif cycle_changed
          merged.delete(ANCHOR_KEY)
        end
      end

      def parse_credit_expiry(value, values)
        raw = value.to_s.strip
        return nil if raw.empty?

        date = parse_date(raw) || raise(InvalidError, 'credit_expires_on must be a valid date (YYYY-MM-DD).')
        raise InvalidError, 'credit_expires_on must be in the future.' if date <= today_in_zone(values)

        date
      end

      def update_credit_expiry!(account_id, date, values)
        zone = billing_zone(values)
        expires_at = zone.local(date.year, date.month, date.day, 23, 59, 59)
        AiToolsAiCreditLot.where(account_id: account_id).where('remaining > 0')
                      .update_all(expires_at: expires_at, updated_at: Time.current)
      end

      def credit_expires_on(account_id, values)
        expiry = AiToolsAiCreditLot.where(account_id: account_id).where('remaining > 0')
                               .where.not(expires_at: nil).minimum(:expires_at)
        expiry&.in_time_zone(billing_zone(values))&.to_date&.iso8601
      end

      def parse_date(value)
        Date.iso8601(value.to_s)
      rescue ArgumentError
        nil
      end

      def billing_zone(values)
        ActiveSupport::TimeZone[values['billing_timezone'].to_s] || ActiveSupport::TimeZone['UTC']
      end

      def today_in_zone(values)
        Time.current.in_time_zone(billing_zone(values)).to_date
      end

      def effective_cycle_day(values)
        (values['billing_cycle_day'] || 1).to_i.clamp(1, 28)
      end

      def effective_billing_timezone(values)
        values['billing_timezone'].to_s.presence || 'UTC'
      end

      def normalise_cycle_settings!(merged)
        if merged.key?("billing_cycle_day")
          raw = merged["billing_cycle_day"].to_s.strip
          if raw.empty?
            merged.delete("billing_cycle_day")
          elsif !raw.match?(/\A\d+\z/) || !raw.to_i.between?(1, 28)
            raise InvalidError, "billing_cycle_day must be a whole number from 1 to 28."
          else
            merged["billing_cycle_day"] = raw.to_i
          end
        end
        return unless merged.key?("billing_timezone")

        raw = merged["billing_timezone"].to_s.strip
        if raw.empty?
          merged.delete("billing_timezone")
        elsif ActiveSupport::TimeZone[raw].nil? || raw.length > 100
          raise InvalidError, "billing_timezone must be a valid timezone."
        else
          merged["billing_timezone"] = raw
        end
      end
    end
  end
end