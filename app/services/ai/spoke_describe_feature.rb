# Super admin controls for the "Generate with AI" button of the spoke form, stored per account as hub settings.
# The switch defaults to enabled; the daily cap (`spokeAiDescribeMaxPerDay`) defaults to 0, meaning unlimited.
# Uses are counted from the LLM usage log (source `spoke_describe`) over a rolling 24 hours.
class Ai::SpokeDescribeFeature
  ENABLED = 'spokeAiDescribeEnabled'.freeze
  MAX_PER_DAY = 'spokeAiDescribeMaxPerDay'.freeze
  SOURCE = 'spoke_describe'.freeze
  MAX = 10_000

  class InvalidError < StandardError; end
  class DisabledError < StandardError; end

  class << self
    def enabled?(account_id)
      value = setting(account_id, ENABLED)
      value != false
    end

    def max_per_day(account_id)
      value = setting(account_id, MAX_PER_DAY)
      value.to_s.match?(/\A\d+\z/) ? value.to_i.clamp(0, MAX) : 0
    end

    def status(account_id)
      limit = max_per_day(account_id)
      used = AiToolsAiLlmUsage.where(account_id: account_id, source: SOURCE).where('created_at >= ?', 1.day.ago).count
      { limit: limit, used: used, reached: limit.positive? && used >= limit }
    end

    def payload(account_id)
      { spoke_ai_describe_enabled: enabled?(account_id), spoke_ai_describe_max_per_day: max_per_day(account_id),
        spoke_ai_describe_daily: status(account_id) }
    end

    def check!(account_id)
      raise DisabledError, 'AI description generation is turned off for this account.' unless enabled?(account_id)

      current = status(account_id)
      return unless current[:reached]

      raise InvalidError, "Daily AI description limit reached (#{current[:limit]}). Try again tomorrow."
    end

    def update!(account_id, enabled: nil, max_per_day: nil)
      unless max_per_day.nil? || (max_per_day.to_s.match?(/\A\d{1,5}\z/) && max_per_day.to_i <= MAX)
        raise InvalidError, "Daily limit must be a whole number from 0 to #{MAX}"
      end

      save(account_id, ENABLED, ActiveModel::Type::Boolean.new.cast(enabled) == true) unless enabled.nil?
      save(account_id, MAX_PER_DAY, max_per_day.to_i) unless max_per_day.nil?
      payload(account_id)
    end

    private

    def setting(account_id, name)
      row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: name, is_active: true)
      row && (row.value.presence || row.default_value).to_h['value']
    end

    def save(account_id, name, value)
      row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: name)
      config = { 'name' => name, 'type' => 'setting', 'value' => value }
      row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
    end
  end
end
