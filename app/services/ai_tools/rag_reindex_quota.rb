module AiTools
  # Shared RAG embedding token meter. Website/URL re-indexes and uploaded files
  # both add tokens to the same account bucket. Every complete block of
  # `rag_reindex_tokens_per_credit` tokens (default below) consumes one AI
  # reply/credit from the shared AI quota.
  class RagReindexQuota
    KEY = 'rag_reindex_tokens_per_credit'.freeze
    DEFAULT_TOKENS_PER_CREDIT = 50_000

    class << self
      def status(account_id)
        bucket = bucket_for(account_id)
        ai = AiTools::AiQuota.status(account_id)
        paused = paused_run(account_id)
        per_credit = tokens_per_credit(account_id)
        {
          enabled: ai[:enabled], mode: ai[:mode],
          unit: ai[:mode] == AiTools::AiQuota::MODE_CREDIT ? 'credits' : 'ai_replies',
          tokens_per_credit: per_credit,
          default_tokens_per_credit: DEFAULT_TOKENS_PER_CREDIT,
          tokens_used: bucket.tokens_used.to_i,
          credits_used: bucket.credits_charged.to_i,
          free: per_credit.zero?,
          credits_due: per_credit.zero? ? 0 : bucket.tokens_used.to_i / per_credit,
          pending_tokens: per_credit.zero? ? 0 : bucket.tokens_used.to_i % per_credit,
          tokens_until_next_credit: per_credit.zero? ? nil : per_credit - (bucket.tokens_used.to_i % per_credit),
          used: bucket.credits_charged.to_i,
          limit: ai[:limit], remaining: ai[:remaining], unlimited: ai[:unlimited],
          period_start: bucket.period_start&.iso8601, period_end: ai[:period_end],
          paused: paused.present?, pause_reason: paused&.pause_reason,
          pending_pages: paused&.pending_pages.to_i, pending_chunks: paused&.pending_chunks.to_i
        }
      end

      def tokens_per_credit(account_id)
        raw = AiTools::Limits.setting_values(account_id)[KEY]
        return DEFAULT_TOKENS_PER_CREDIT if raw.blank?

        # An explicit 0 means knowledge-base indexing is never charged.
        [raw.to_i, 0].max
      end

      def available?(account_id)
        ai = AiTools::AiQuota.status(account_id)
        return false unless ai[:enabled]

        ai[:unlimited] || ai[:remaining].to_i.positive?
      end

      # Guard for embedding/OCR/vision work. Restores the previous permissive
      # behavior when the account has no active AI service route; otherwise
      # refuses to spend provider calls when the balance is exhausted.
      def ensure_available!(account_id, message: 'Not enough AI credits for knowledge base indexing. Please top up AI credits and try again.')
        raise AiTools::Limits::LimitError, Ai::Availability::DISABLED_MESSAGE if Ai::Availability.disabled?(account_id)
        return true unless AiTools::AiQuota.active?(account_id)
        return true if available?(account_id)

        raise AiTools::Limits::LimitError, message
      end

      def check_for_run!(account_id, _sources = nil)
        raise AiTools::Limits::LimitError, Ai::Availability::DISABLED_MESSAGE if Ai::Availability.disabled?(account_id)
        if paused_run(account_id)
          raise AiTools::Limits::LimitError,
                'A RAG re-index is paused while waiting for AI credits. Add credits to resume it.'
        end
        return true if available?(account_id)

        raise AiTools::Limits::LimitError, 'Not enough AI credits for RAG re-indexing. Please top up and try again.'
      end

      # Creates one usage row per source without charging. Charging is based on
      # actual embedding tokens after each successful save.
      def consume_for_run!(account_id:, run:, sources:)
        ensure_usage_rows!(account_id, run, sources)
      end

      def ensure_usage_rows!(account_id, run, sources)
        mode = AiTools::AiQuota.mode_for(account_id)
        period = mode == AiTools::AiQuota::MODE_CYCLE ? current_period_start(account_id) : nil
        normalize_sources(sources).map do |source|
          AiToolsRagReindexUsage.find_or_create_by!(
            account_id: account_id, hub_config_id: source[:hub_config_id], run_id: run.id
          ) do |usage|
            usage.source_key = source[:source_key]
            usage.mode = mode
            usage.source_type = 'reindex'
            usage.period_start = period
            usage.cycle_id = AiTools::BillingCycle.current_id(account_id)
          end
        end
      end

      def record_tokens!(account_id:, tokens:, usage:, embedding_calls: 1, provider_cost_usd: nil)
        tokens = tokens.to_i
        return { ok: true, charged: 0 } unless tokens.positive?

        result = nil
        ActiveRecord::Base.transaction do
          bucket = locked_bucket_for(account_id)
          bucket.update!(tokens_used: bucket.tokens_used.to_i + tokens)
          usage.update!(
            input_tokens: usage.input_tokens.to_i + tokens,
            embedding_calls: usage.embedding_calls.to_i + embedding_calls.to_i,
            provider_cost_usd: usage.provider_cost_usd.to_d + provider_cost_usd.to_d
          )
          result = charge_completed_blocks!(account_id, bucket, usage)
          result = result.merge(
            tokens_used: bucket.tokens_used.to_i,
            credits_due: status_blocks(account_id, bucket)[:due],
            pending_tokens: status_blocks(account_id, bucket)[:pending]
          )
        end
        result
      end

      def file_usage_for(account_id, hub_config, source_key, source_type: 'file')
        mode = AiTools::AiQuota.mode_for(account_id)
        AiToolsRagReindexUsage.create!(
          account_id: account_id, hub_config_id: hub_config.id, run_id: nil,
          source_key: source_key, source_type: source_type, mode: mode,
          cycle_id: AiTools::BillingCycle.current_id(account_id),
          period_start: mode == AiTools::AiQuota::MODE_CYCLE ? current_period_start(account_id) : nil
        )
      end

      def settle!(account_id)
        result = nil
        ActiveRecord::Base.transaction do
          bucket = locked_bucket_for(account_id)
          result = charge_completed_blocks!(account_id, bucket, nil)
        end
        result
      end

      def reset_cycle!(account_id)
        key, period = bucket_key_for(account_id)
        bucket = AiToolsRagEmbeddingBucket.find_or_create_by!(account_id: account_id, bucket_key: key) do |row|
          row.period_start = period
        end
        bucket.update!(tokens_used: 0, credits_charged: 0)
        bucket.charges.delete_all
      end

      private

      def status_blocks(account_id, bucket)
        per_credit = tokens_per_credit(account_id)
        return { due: 0, pending: 0 } if per_credit.zero?

        { due: bucket.tokens_used.to_i / per_credit, pending: bucket.tokens_used.to_i % per_credit }
      end

      def charge_completed_blocks!(account_id, bucket, usage)
        per_credit = tokens_per_credit(account_id)
        return { ok: true, charged: 0, credits_charged: bucket.credits_charged.to_i } if per_credit.zero?

        credits_due = bucket.tokens_used.to_i / per_credit
        new_credits = credits_due - bucket.credits_charged.to_i
        return { ok: true, charged: 0, credits_charged: bucket.credits_charged.to_i } unless new_credits.positive?

        charge = AiToolsRagEmbeddingCharge.find_or_create_by!(bucket_id: bucket.id, block_number: credits_due) do |row|
          row.account_id = account_id
          row.credits = 0
        end
        result = AiTools::AiQuota.consume!(
          account_id, amount: new_credits, reason: 'rag_reindex',
                      reference: { type: 'rag_embedding_charge', id: charge.id }
        )
        return { ok: false, charged: 0, credits_charged: bucket.credits_charged.to_i } unless result[:ok]

        charge.update!(credits: new_credits)
        bucket.update!(credits_charged: credits_due)
        usage&.update!(credits_charged: usage.credits_charged.to_i + new_credits)
        { ok: true, charged: new_credits, credits_charged: credits_due }
      end

      def paused_run(account_id)
        AiToolsRagRun.paused.where(account_id: account_id).latest_first.first
      end

      def bucket_for(account_id)
        key, period = bucket_key_for(account_id)
        cycle_id = AiTools::BillingCycle.current_id(account_id)
        bucket = AiToolsRagEmbeddingBucket.find_or_initialize_by(account_id: account_id, bucket_key: key)
        if bucket.new_record?
          bucket.period_start = period
          bucket.cycle_id = cycle_id
          bucket.save!
        elsif bucket.cycle_id.nil? && cycle_id
          bucket.update_column(:cycle_id, cycle_id)
        end
        bucket
      rescue ActiveRecord::RecordNotUnique
        AiToolsRagEmbeddingBucket.find_by!(account_id: account_id, bucket_key: key)
      end

      def locked_bucket_for(account_id)
        bucket = bucket_for(account_id)
        AiToolsRagEmbeddingBucket.lock.find(bucket.id)
      end

      def bucket_key_for(account_id)
        ai = AiTools::AiQuota.status(account_id)
        return ['credit', nil] if ai[:mode] == AiTools::AiQuota::MODE_CREDIT

        start = ai[:period_start] && Time.zone.parse(ai[:period_start].to_s)
        ["cycle:#{start&.iso8601 || 'unknown'}", start]
      end

      def current_period_start(account_id)
        value = AiTools::AiQuota.status(account_id)[:period_start]
        value && Time.zone.parse(value.to_s)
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
    end
  end
end
