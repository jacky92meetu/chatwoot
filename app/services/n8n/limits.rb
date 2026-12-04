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
      'rag_reindex_attempts' => 'RAG re-index attempts / cycle',
      'ai_replies_month' => 'AI replies / month'
    }.freeze

    def self.limit_for(account_id, key)
      raw = setting_values(account_id)
      value = raw[key.to_s]
      number = value.to_i
      number.positive? ? number : nil
    end

    def self.usage(account_id)
      KEYS.keys.index_with { |key| usage_for(account_id, key) }
    end

    def self.usage_for(account_id, key)
      case key.to_s
      when 'spokes' then N8nSpokeConfig.where(account_id: account_id, is_active: true).count
      when 'spoke_imports' then N8nSpokeImport.where(account_id: account_id, is_active: true).count
      when 'rag_sources' then N8nHubConfig.where(account_id: account_id, config_type: 'rag_site').count
      when 'rag_pages' then rag_pages_used(account_id)
      when 'ai_replies_month' then N8n::AiQuota.cycle_used_for(account_id)
      when 'rag_reindex_attempts' then rag_reindex_used(account_id)
      else 0
      end
    end

    def self.rag_pages_used(account_id)
      N8nRagRun.connection.select_value(
        N8nRagRun.sanitize_sql_array(
          ['SELECT count(*) FROM n8n_rag_pages WHERE account_id = :a', { a: account_id }]
        )
      ).to_i
    end

    def self.rag_reindex_used(account_id)
      N8n::RagReindexQuota.status(account_id)[:used].to_i
    end

    def self.status(account_id)
      quota = N8n::AiQuota.status(account_id)
      used = KEYS.keys.index_with { |key| key == 'ai_replies_month' ? quota[:used].to_i : usage_for(account_id, key) }
      KEYS.map do |key, label|
        next ai_replies_status(quota) if key == 'ai_replies_month'
        next rag_reindex_status(account_id) if key == 'rag_reindex_attempts'

        limit = limit_for(account_id, key)
        {
          key: key, label: label, used: used[key].to_i, limit: limit,
          remaining: limit ? [limit - used[key].to_i, 0].max : nil,
          unlimited: limit.nil?
        }
      end
    end

    def self.ai_replies_status(quota)
      if quota[:mode] == N8n::AiQuota::MODE_CREDIT
        { key: 'ai_replies_month', label: 'AI credits', used: nil, limit: nil, remaining: quota[:remaining].to_i,
          unlimited: false, mode: 'credit', exhausted: quota[:exhausted] }
      else
        { key: 'ai_replies_month', label: KEYS['ai_replies_month'], used: quota[:used].to_i, limit: quota[:limit],
          remaining: quota[:remaining], unlimited: quota[:unlimited], mode: 'cycle', reset_at: quota[:reset_at] }
      end
    end

    def self.rag_reindex_status(account_id)
      quota = N8n::RagReindexQuota.status(account_id)
      label = quota[:mode] == N8n::AiQuota::MODE_CREDIT ? 'RAG re-index credits' : KEYS['rag_reindex_attempts']
      {
        key: 'rag_reindex_attempts',
        label: label,
        used: quota[:used],
        limit: quota[:limit],
        remaining: quota[:remaining],
        unlimited: quota[:unlimited],
        mode: quota[:mode],
        credit_cost: quota[:credit_cost],
        available_attempts: quota[:available_attempts],
        reset_at: quota[:period_end]
      }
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
      return !N8n::AiQuota.available?(account_id) if key.to_s == 'ai_replies_month'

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
