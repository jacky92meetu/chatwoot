# Controls for the "AI reply suggestion" button of the conversation reply box.
# The super admin switch (`replySuggestionEnabled`, default on) and the daily cap (`replySuggestionMaxPerDay`, 0 = unlimited) are hub settings
# only the super admin can change. The account admin has its own on/off setting (`replySuggestionAccountEnabled`, default on);
# the button is available only while both switches are on. Uses are counted from the LLM usage log (source `reply_suggestion`,
# chat calls only) over a rolling 24 hours.
class Ai::ReplySuggestionFeature
  ENABLED = 'replySuggestionEnabled'.freeze
  ACCOUNT_ENABLED = 'replySuggestionAccountEnabled'.freeze
  MAX_PER_DAY = 'replySuggestionMaxPerDay'.freeze
  SOURCE = 'reply_suggestion'.freeze
  ACTION = 'reply_suggestion'.freeze
  MAX = 10_000

  class InvalidError < StandardError; end
  class DisabledError < StandardError; end

  class << self
    def enabled?(account_id)
      setting(account_id, ENABLED) != false
    end

    def account_enabled?(account_id)
      setting(account_id, ACCOUNT_ENABLED) != false
    end

    def active?(account_id)
      Ai::Availability.enabled?(account_id) && enabled?(account_id) && account_enabled?(account_id)
    end

    def max_per_day(account_id)
      value = setting(account_id, MAX_PER_DAY)
      value.to_s.match?(/\A\d+\z/) ? value.to_i.clamp(0, MAX) : 0
    end

    def status(account_id)
      limit = max_per_day(account_id)
      runs = AiToolsAiLlmUsage.where(account_id: account_id, source: SOURCE, kind: 'chat').where('created_at >= ?', 1.day.ago)
      used = runs.count
      reached = limit.positive? && used >= limit
      freeing = reached ? runs.order(:created_at).offset(used - limit).pick(:created_at) : nil
      { limit: limit, used: used, reached: reached,
        seconds_until_available: freeing ? [(freeing + 1.day - Time.current).ceil, 0].max : 0 }
    end

    def payload(account_id)
      { reply_suggestion_enabled: enabled?(account_id), reply_suggestion_account_enabled: account_enabled?(account_id),
        reply_suggestion_max_per_day: max_per_day(account_id), reply_suggestion_daily: status(account_id),
        reply_suggestion_charge: Ai::ActionCharges.amount_for(account_id, ACTION) }
    end

    def configured?(account_id)
      enabled?(account_id) && account_enabled?(account_id)
    end

    # What the agent dashboard needs to show the button and its meter.
    def agent_payload(account_id)
      payload(account_id).merge(available: active?(account_id),
                                configured: configured?(account_id),
                                ai_enabled: Ai::Availability.enabled?(account_id))
    end

    def check!(account_id)
      raise DisabledError, Ai::Availability::DISABLED_MESSAGE if Ai::Availability.disabled?(account_id)
      raise DisabledError, 'AI reply suggestions are turned off for this account.' unless active?(account_id)

      current = status(account_id)
      return unless current[:reached]

      raise InvalidError, "Daily AI reply suggestion limit reached (#{current[:limit]}). Try again tomorrow."
    end

    def update!(account_id, enabled: nil, max_per_day: nil, account_enabled: nil)
      unless max_per_day.nil? || (max_per_day.to_s.match?(/\A\d{1,5}\z/) && max_per_day.to_i <= MAX)
        raise InvalidError, "Daily limit must be a whole number from 0 to #{MAX}"
      end

      save(account_id, ENABLED, cast(enabled)) unless enabled.nil?
      save(account_id, ACCOUNT_ENABLED, cast(account_enabled)) unless account_enabled.nil?
      save(account_id, MAX_PER_DAY, max_per_day.to_i) unless max_per_day.nil?
      payload(account_id)
    end

    private

    def cast(value)
      ActiveModel::Type::Boolean.new.cast(value) == true
    end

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
