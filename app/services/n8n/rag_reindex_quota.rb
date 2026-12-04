module N8n
  # Meters RAG re-index attempts as a total-per-cycle counter or as AI credits
  # charged per source. A run consumes units before crawling, even when no page
  # content changes, because the crawler/worker work has already started.
  class RagReindexQuota
    KEY = 'rag_reindex_attempts'.freeze
    DEFAULT_CREDIT_COST = 1

    class << self
      def status(account_id)
        config = config_for(account_id)
        credit_mode?(account_id) ? credit_status(account_id, config) : cycle_status(account_id, config)
      end

      def check_for_run!(account_id, sources)
        sources = normalize_sources(sources)
        return true if sources.empty?
        return check_credit!(account_id, sources.length) if credit_mode?(account_id)

        check_cycle!(account_id, sources.length)
      end

      def consume_for_run!(account_id:, run:, sources:)
        sources = normalize_sources(sources).reject { |source| usage_exists?(account_id, run, source) }
        return [] if sources.empty?

        check_for_run!(account_id, sources)
        mode = mode_for(account_id)
        period = mode == N8n::AiQuota::MODE_CYCLE ? period_start(account_id) : nil
        created = []
        ActiveRecord::Base.transaction do
          sources.each { |source| created << create_usage!(account_id, run, source, mode, period) }
        end
        N8n::AiQuota.notify_status(account_id) if mode == N8n::AiQuota::MODE_CYCLE && created.any?
        created
      end

      private

      def config_for(account_id)
        value = positive_integer(N8n::Limits.setting_values(account_id)[KEY])
        { limit: value, credit_cost: value || DEFAULT_CREDIT_COST }
      end

      def mode_for(account_id)
        N8n::AiQuota.mode_for(account_id)
      end

      def credit_mode?(account_id)
        mode_for(account_id) == N8n::AiQuota::MODE_CREDIT
      end

      def check_cycle!(account_id, source_count)
        limit = config_for(account_id)[:limit]
        return true unless limit

        used = cycle_used(account_id)
        return true if used + source_count <= limit

        raise N8n::Limits::LimitError,
              "RAG re-index attempt limit exceeded (#{used + source_count}/#{limit}; this run needs #{source_count})."
      end

      def check_credit!(account_id, source_count)
        needed = config_for(account_id)[:credit_cost] * source_count
        balance = N8n::AiQuota.status(account_id)[:remaining].to_i
        return true if balance >= needed

        raise N8n::Limits::LimitError,
              "Not enough AI credits for RAG re-index (#{needed} required, #{balance} available)."
      end

      def create_usage!(account_id, run, source, mode, period)
        cost = mode == N8n::AiQuota::MODE_CREDIT ? config_for(account_id)[:credit_cost] : 0
        usage = N8nRagReindexUsage.create!(
          account_id: account_id,
          hub_config_id: source[:hub_config_id],
          source_key: source[:source_key],
          run_id: run.id,
          mode: mode,
          credits_charged: cost,
          period_start: period
        )
        charge_credits!(account_id, usage, cost) if mode == N8n::AiQuota::MODE_CREDIT
        usage
      end

      def charge_credits!(account_id, usage, cost)
        result = N8n::AiQuota.consume!(
          account_id,
          reference: { type: 'rag_reindex_usage', id: usage.id },
          amount: cost,
          reason: 'rag_reindex'
        )
        return if result[:ok]

        raise N8n::Limits::LimitError,
              "Not enough AI credits for RAG re-index (needed #{cost}). Please top up and try again."
      end

      def usage_exists?(account_id, run, source)
        N8nRagReindexUsage.exists?(
          account_id: account_id,
          hub_config_id: source[:hub_config_id],
          run_id: run.id
        )
      end

      def normalize_sources(sources)
        normalized = Array(sources).filter_map do |source|
          data = source.respond_to?(:to_h) ? source.to_h.stringify_keys : {}
          id = data['hub_config_id'].presence || data['id'].presence
          next unless id

          { hub_config_id: id, source_key: (data['source_key'].presence || id).to_s }
        end
        normalized.uniq { |source| source[:hub_config_id] }
      end

      def cycle_used(account_id)
        period = period_start(account_id)
        return 0 unless period

        scope = N8nRagReindexUsage.where(account_id: account_id, period_start: period)
        renewal = N8nAiPackageRenewal.latest_for(account_id, period_start: period)
        scope = scope.where('created_at > ?', renewal.renewed_at) if renewal
        scope.count
      end

      def period_start(account_id)
        value = N8n::AiQuota.status(account_id)[:period_start]
        value && Time.zone.parse(value)
      end

      def cycle_status(account_id, config)
        quota = N8n::AiQuota.status(account_id)
        period = quota[:period_start] && Time.zone.parse(quota[:period_start])
        used = cycle_used(account_id)
        limit = config[:limit]
        {
          enabled: true, mode: N8n::AiQuota::MODE_CYCLE, used: used, limit: limit,
          remaining: limit ? [limit - used, 0].max : nil, unlimited: limit.nil?,
          period_start: period&.iso8601, period_end: quota[:period_end]
        }
      end

      def credit_status(account_id, config)
        balance = N8n::AiQuota.status(account_id)[:remaining].to_i
        cost = config[:credit_cost]
        {
          enabled: true, mode: N8n::AiQuota::MODE_CREDIT, used: nil, limit: nil,
          remaining: balance, balance: balance, credit_cost: cost,
          available_attempts: balance / cost, unlimited: false
        }
      end

      def positive_integer(value)
        number = value.to_i
        number.positive? ? number : nil
      end
    end
  end
end
