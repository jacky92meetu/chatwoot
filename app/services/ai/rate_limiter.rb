# Shared account/provider/model token bucket and concurrency gate in Redis.
# It smooths bursts before they hit OpenRouter and lets reply jobs reschedule
# instead of immediately failing with a provider 429.
module Ai
  class RateLimiter
    class Exceeded < StandardError
      attr_reader :retry_after

      def initialize(message = 'AI rate limit reached', retry_after: 1)
        super(message)
        @retry_after = retry_after.to_f
      end
    end

    class << self
      def acquire!(account_id:, provider:, model:)
        return nil if account_id.blank?

        config = Ai::RateLimitSettings.for(account_id)
        return nil unless config['enabled']

        minute = Time.current.utc.to_i / 60
        rate_key = "alfred:ai:rate:#{account_id}:#{provider}:#{model}:#{minute}"
        count = Redis::Alfred.incr(rate_key)
        Redis::Alfred.expire(rate_key, 61) if count == 1
        if count > config['requests_per_minute']
          decrement(rate_key)
          retry_after = 60 - (Time.current.utc.to_i % 60)
          raise Exceeded.new("OpenRouter rate limit reached (#{config['requests_per_minute']}/min)", retry_after: retry_after)
        end

        concurrency_key = "alfred:ai:concurrency:#{provider}:#{account_id}"
        active = Redis::Alfred.incr(concurrency_key)
        Redis::Alfred.expire(concurrency_key, 120) if active == 1
        if active > config['max_concurrent']
          decrement(concurrency_key)
          raise Exceeded.new("OpenRouter concurrency limit reached (#{config['max_concurrent']})", retry_after: 5)
        end

        { concurrency_key: concurrency_key }
      rescue Exceeded
        raise
      rescue StandardError => e
        Rails.logger.warn("[Ai::RateLimiter] unavailable: #{e.class}: #{e.message}")
        nil
      end

      def release(token)
        return unless token.is_a?(Hash) && token[:concurrency_key]

        decrement(token[:concurrency_key])
      rescue StandardError => e
        Rails.logger.warn("[Ai::RateLimiter] release failed: #{e.class}: #{e.message}")
      end

      private

      def decrement(key)
        Redis::Alfred.with do |connection|
          value = connection.decr(key)
          connection.del(key) if value.to_i <= 0
        end
      end
    end
  end
end