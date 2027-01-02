# Per-account wait (in minutes) before another RAG re-index run can be started, stored in the
# `ragReindexCooldownMinutes` hub setting. Only the super admin dashboard can change it.
class Ai::ReindexCooldown
  NAME = 'ragReindexCooldownMinutes'.freeze
  DEFAULT_MINUTES = 5
  MAX_RUNS_NAME = 'ragReindexMaxRunsPerDay'.freeze
  MAX_RUNS_LIMIT = 1000
  MAX_MINUTES = 1440

  class InvalidError < StandardError; end

  class << self
    def minutes(account_id)
      row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME, is_active: true)
      value = row && (row.value.presence || row.default_value).to_h['value']
      value.to_s.match?(/\A\d+\z/) ? value.to_i.clamp(0, MAX_MINUTES) : DEFAULT_MINUTES
    end

    def duration(account_id)
      minutes(account_id).minutes
    end

    def payload(account_id)
      { reindex_cooldown_minutes: minutes(account_id), reindex_max_runs_per_day: max_runs_per_day(account_id),
        reindex_daily: daily_status(account_id), reindex_wait_seconds: wait_seconds(account_id) }
    end

    # Re-index runs and file uploads (incl. text edits) allowed together in a rolling 24 hours. 0 means no limit.
    def max_runs_per_day(account_id)
      row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: MAX_RUNS_NAME, is_active: true)
      value = row && (row.value.presence || row.default_value).to_h['value']
      value.to_s.match?(/\A\d+\z/) ? value.to_i.clamp(0, MAX_RUNS_LIMIT) : 0
    end

    def daily_status(account_id)
      limit = max_runs_per_day(account_id)
      times = limit.positive? ? used_at(account_id) : []
      used = times.size
      reached = limit.positive? && used >= limit
      # The use that frees a slot is the (used - limit + 1)th oldest one.
      freeing = reached ? times.sort[used - limit] : nil
      { limit: limit, used: used, reached: reached,
        seconds_until_available: freeing ? [(freeing + 1.day - Time.current).ceil, 0].max : 0 }
    end

    # Seconds left of the short wait between two re-index runs.
    def wait_seconds(account_id)
      last = AiToolsRagRun.where(account_id: account_id).order(started_at: :desc).pick(:started_at)
      return 0 unless last

      [((last + duration(account_id)) - Time.current).ceil, 0].max
    end

    def update_max_runs!(account_id, value)
      unless value.to_s.match?(/\A\d{1,4}\z/) && value.to_i <= MAX_RUNS_LIMIT
        raise InvalidError, "Daily re-index limit must be a whole number from 0 to #{MAX_RUNS_LIMIT}"
      end

      row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: MAX_RUNS_NAME)
      config = { 'name' => MAX_RUNS_NAME, 'type' => 'setting', 'value' => value.to_i }
      row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
    end

    def update!(account_id, value)
      unless value.to_s.match?(/\A\d{1,4}\z/) && value.to_i <= MAX_MINUTES
        raise InvalidError, "Wait time must be a whole number of minutes from 0 to #{MAX_MINUTES}"
      end

      row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: NAME)
      config = { 'name' => NAME, 'type' => 'setting', 'value' => value.to_i }
      row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
      payload(account_id)
    end

    private

    def used_at(account_id)
      since = 1.day.ago
      AiToolsRagRun.where(account_id: account_id).where('started_at >= ?', since).pluck(:started_at) +
        AiToolsRagUpload.where(account_id: account_id).where('created_at >= ?', since).pluck(:created_at)
    end
  end
end
