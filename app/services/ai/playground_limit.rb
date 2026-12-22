# Per-account cap on AI playground replies that incur LLM cost in a rolling 24 hours, stored in the
# `playgroundMaxRepliesPerDay` hub setting. Only the super admin dashboard can change it. 0 means no limit.
class Ai::PlaygroundLimit
  NAME = 'playgroundMaxRepliesPerDay'.freeze
  MAX = 10_000

  class InvalidError < StandardError; end

  class << self
    def max_per_day(account_id)
      row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME, is_active: true)
      value = row && (row.value.presence || row.default_value).to_h['value']
      value.to_s.match?(/\A\d+\z/) ? value.to_i.clamp(0, MAX) : 0
    end

    def status(account_id)
      limit = max_per_day(account_id)
      runs = limit.positive? ? AiToolsAiPlaygroundRun.where(account_id: account_id).where('created_at >= ?', 1.day.ago) : AiToolsAiPlaygroundRun.none
      used = runs.count
      reached = limit.positive? && used >= limit
      freeing = reached ? runs.order(:created_at).offset(used - limit).pick(:created_at) : nil
      { limit: limit, used: used, reached: reached,
        seconds_until_available: freeing ? [(freeing + 1.day - Time.current).ceil, 0].max : 0 }
    end

    def payload(account_id)
      { playground_max_replies_per_day: max_per_day(account_id), playground_daily: status(account_id) }
    end

    def check!(account_id)
      current = status(account_id)
      return unless current[:reached]

      raise InvalidError, "Daily AI playground limit reached (#{current[:limit]} replies per 24 hours). " \
                          "Try again in #{(current[:seconds_until_available] / 60.0).ceil} minutes."
    end

    def update!(account_id, value)
      unless value.to_s.match?(/\A\d{1,5}\z/) && value.to_i <= MAX
        raise InvalidError, "Playground daily limit must be a whole number from 0 to #{MAX}"
      end

      row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: NAME)
      config = { 'name' => NAME, 'type' => 'setting', 'value' => value.to_i }
      row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
      payload(account_id)
    end
  end
end
