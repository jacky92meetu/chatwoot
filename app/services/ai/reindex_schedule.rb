# Per-account automatic RAG re-index schedule, stored in the `rag_reindex_cron` hub setting and
# consumed by Ai::RagReindexDispatchJob. Only the super admin dashboard can change it.
class Ai::ReindexSchedule
  NAME = 'rag_reindex_cron'.freeze
  OFF = 'off'.freeze
  OPTIONS = [OFF, *Ai::RagReindexDispatchJob::INTERVALS.keys].freeze

  class InvalidError < StandardError; end

  class << self
    def value(account_id)
      row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME, is_active: true)
      current = row && (row.value.presence || row.default_value).to_h['value'].to_s.strip.downcase
      OPTIONS.include?(current) ? current : OFF
    end

    def payload(account_id)
      { reindex_schedule: value(account_id), options: OPTIONS }
    end

    def update!(account_id, value)
      value = value.to_s.strip.downcase
      raise InvalidError, "Schedule must be one of: #{OPTIONS.join(', ')}" unless OPTIONS.include?(value)

      row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: NAME)
      config = { 'name' => NAME, 'type' => 'setting', 'value' => value }
      row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
      payload(account_id)
    end
  end
end
