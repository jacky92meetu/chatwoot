# Per-account wait (in minutes) before another RAG re-index run can be started, stored in the
# `ragReindexCooldownMinutes` hub setting. Only the super admin dashboard can change it.
class Ai::ReindexCooldown
  NAME = 'ragReindexCooldownMinutes'.freeze
  DEFAULT_MINUTES = 5
  MAX_MINUTES = 1440

  class InvalidError < StandardError; end

  class << self
    def minutes(account_id)
      row = N8nHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME, is_active: true)
      value = row && (row.value.presence || row.default_value).to_h['value']
      value.to_s.match?(/\A\d+\z/) ? value.to_i.clamp(0, MAX_MINUTES) : DEFAULT_MINUTES
    end

    def duration(account_id)
      minutes(account_id).minutes
    end

    def payload(account_id)
      { reindex_cooldown_minutes: minutes(account_id) }
    end

    def update!(account_id, value)
      unless value.to_s.match?(/\A\d{1,4}\z/) && value.to_i <= MAX_MINUTES
        raise InvalidError, "Wait time must be a whole number of minutes from 0 to #{MAX_MINUTES}"
      end

      row = N8nHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: NAME)
      config = { 'name' => NAME, 'type' => 'setting', 'value' => value.to_i }
      row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
      payload(account_id)
    end
  end
end
