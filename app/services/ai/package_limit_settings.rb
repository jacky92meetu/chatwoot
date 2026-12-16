# Per-account package quota/limit values stored in the `package_limit` hub setting.
module Ai
  class PackageLimitSettings
    NAME = N8n::Limits::SETTING_NAME
    NUMERIC_KEYS = %w[spokes spoke_imports rag_sources rag_pages keyword_rules ai_replies_month
                      rag_reindex_tokens_per_credit credit_expiry_days].freeze
    ZERO_ALLOWED_KEYS = %w[rag_reindex_tokens_per_credit keyword_rules].freeze

    class InvalidError < StandardError; end

    class << self
      def payload(account_id)
        { values: N8n::Limits.setting_values(account_id) }
      end

      def update!(account_id, values)
        input = (values.respond_to?(:to_unsafe_h) ? values.to_unsafe_h : values.to_h).stringify_keys
        merged = N8n::Limits.setting_values(account_id).merge(input.slice('ai_quota_mode', *NUMERIC_KEYS))
        merged.delete('rag_reindex_attempts')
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
        HubSettingStore.write_value!(account_id, NAME, merged,
                                     description: 'Per-account package limits. 0 or blank means unlimited.')
        payload(account_id)
      end
    end
  end
end