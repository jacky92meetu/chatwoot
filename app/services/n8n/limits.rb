module N8n
  # Central per-account limits stored in the `package_limit` hub setting.
  # 0, blank, or missing values mean unlimited.
  class Limits
    class LimitError < StandardError; end

    SETTING_NAME = 'package_limit'.freeze
    KEYS = {
      'spokes' => 'API spokes',
      'spoke_imports' => 'OpenAPI/Swagger imports',
      'rag_sources' => 'Knowledge base sources',
      'rag_pages' => 'Indexed pages',
      'ai_replies_month' => 'AI replies / month'
    }.freeze

    def self.limit_for(account_id, key)
      raw = setting_values(account_id)
      value = raw[key.to_s]
      number = value.to_i
      number.positive? ? number : nil
    end

    def self.usage(account_id)
      KEYS.keys.to_h { |key| [key, usage_for(account_id, key)] }
    end

    def self.usage_for(account_id, key)
      case key.to_s
      when 'spokes'
        N8nSpokeConfig.where(account_id: account_id, is_active: true).count
      when 'spoke_imports'
        N8nSpokeImport.where(account_id: account_id, is_active: true).count
      when 'rag_sources'
        N8nHubConfig.where(account_id: account_id, config_type: 'rag_site').count
      when 'rag_pages'
        N8nRagRun.connection.select_value(
          N8nRagRun.sanitize_sql_array(
            ["SELECT count(DISTINCT metadata->>'source') FROM n8n_docs WHERE account_id = :a",
             { a: account_id }]
          )
        ).to_i
      when 'ai_replies_month'
        N8nRagRun.connection.select_value(
          N8nRagRun.sanitize_sql_array(
            ["SELECT count(*) FROM n8n_chat_history WHERE account_id = :a AND role = 'assistant' AND created_at >= :start",
             { a: account_id, start: Time.current.beginning_of_month }]
          )
        ).to_i
      else
        0
      end
    end

    def self.status(account_id)
      used = usage(account_id)
      KEYS.map do |key, label|
        limit = limit_for(account_id, key)
        {
          key: key, label: label, used: used[key].to_i, limit: limit,
          remaining: limit ? [limit - used[key].to_i, 0].max : nil,
          unlimited: limit.nil?
        }
      end
    end

    def self.present?(account_id)
      KEYS.keys.any? { |key| limit_for(account_id, key) }
    end

    def self.check!(account_id, key, adding: 1)
      limit = limit_for(account_id, key)
      return if limit.nil?

      used = usage_for(account_id, key).to_i
      return if used + adding <= limit

      label = KEYS[key.to_s] || key.to_s
      raise LimitError, "#{label} limit reached (#{limit}). Please contact your administrator."
    end

    def self.exceeded?(account_id, key)
      limit = limit_for(account_id, key)
      return false if limit.nil?

      usage_for(account_id, key).to_i >= limit
    end

    def self.check_rag_pages!(account_id, page_count)
      limit = limit_for(account_id, 'rag_pages')
      return if limit.nil? || page_count <= limit

      raise LimitError, "Indexed page limit exceeded (#{page_count} pages, limit #{limit}). Please contact your administrator."
    end

    def self.setting_values(account_id)
      row = N8nHubConfig.find_by(account_id: account_id, config_type: 'setting', name: SETTING_NAME)
      value = row&.value.presence || row&.default_value
      return {} unless value.is_a?(Hash)

      raw = value['value']
      raw.is_a?(Hash) ? raw : {}
    end
  end
end
