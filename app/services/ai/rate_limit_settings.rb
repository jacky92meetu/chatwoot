# Per-account outbound OpenRouter request smoothing. Optional hub setting
# `aiRateLimit` overrides these safe defaults; environment variables provide
# deployment-wide defaults.
module Ai
  class RateLimitSettings
    NAME = 'aiRateLimit'.freeze
    DEFAULTS = {
      'enabled' => true,
      'requests_per_minute' => 120,
      'max_concurrent' => 10
    }.freeze

    class InvalidError < StandardError; end

    class << self
      def payload(account_id)
        { rate_limit: self.for(account_id) }
      end

      def update!(account_id, attrs)
        input = (attrs.respond_to?(:to_unsafe_h) ? attrs.to_unsafe_h : attrs.to_h).stringify_keys.slice(*DEFAULTS.keys)
        raise InvalidError, 'No rate limit settings supplied.' if input.empty?

        values = self.for(account_id).merge(validate!(input))
        HubSettingStore.write_value!(account_id, NAME, values)
        payload(account_id)
      end

      def for(account_id)
        defaults = {
          'enabled' => ENV.fetch('AI_OPENROUTER_RATE_LIMIT', 'true') != 'false',
          'requests_per_minute' => ENV.fetch('AI_OPENROUTER_RPM', DEFAULTS['requests_per_minute']).to_i,
          'max_concurrent' => ENV.fetch('AI_OPENROUTER_CONCURRENCY', DEFAULTS['max_concurrent']).to_i
        }
        stored = HubSettingStore.effective_value(account_id, NAME, default: {})
        stored = stored.is_a?(Hash) ? stored.slice(*DEFAULTS.keys) : {}
        values = defaults.merge(stored)
        values['enabled'] = ActiveModel::Type::Boolean.new.cast(values['enabled']) != false
        values['requests_per_minute'] = values['requests_per_minute'].to_i.clamp(1, 100_000)
        values['max_concurrent'] = values['max_concurrent'].to_i.clamp(1, 10_000)
        values
      rescue StandardError
        DEFAULTS.merge('enabled' => false)
      end

      private

      def validate!(input)
        input.to_h do |key, value|
          if key == 'enabled'
            [key, ActiveModel::Type::Boolean.new.cast(value) != false]
          else
            max = key == 'requests_per_minute' ? 100_000 : 10_000
            parsed = value.to_s.strip.match?(/\A\d+\z/) ? value.to_i : -1
            raise InvalidError, "#{key} must be a whole number from 1 to #{max}." unless parsed.between?(1, max)

            [key, parsed]
          end
        end
      end
    end
  end
end