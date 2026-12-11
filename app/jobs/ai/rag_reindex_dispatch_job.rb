# Dispatches automatic RAG re-indexes from each account's `rag_reindex_cron`
# hub setting (hourly, daily, weekly, monthly). The schedule ticks every 15
# minutes; an account is only enqueued once its configured interval has elapsed.
class Ai::RagReindexDispatchJob < ApplicationJob
  queue_as :scheduled_jobs

  INTERVALS = {
    'hourly' => 1.hour,
    'daily' => 1.day,
    'weekly' => 1.week,
    'monthly' => 1.month
  }.freeze

  def perform
    N8nHubConfig.where(config_type: 'setting', name: 'rag_reindex_cron', is_active: true).find_each do |config|
      cron = cron_value(config)
      next unless INTERVALS.key?(cron)

      account = config.account
      next unless account
      next if account.suspended?
      next unless N8nTenantRoute.exists?(account_id: account.id, is_active: true)
      next unless enabled_sources?(account.id)

      N8nRagRun.expire_stale!(account.id, batch: false)
      paused = N8nRagRun.paused.where(account_id: account.id).latest_first.first
      if paused
        next unless N8n::RagReindexQuota.available?(account.id)

        Ai::RagIndexJob.perform_later(account.id, paused.id)
        next
      end
      next if N8nRagRun.running.exists?(account_id: account.id)

      last = N8nRagRun.where(account_id: account.id).latest_first.first
      next if last && last.started_at > INTERVALS[cron].ago

      N8n::RagIndexer.new(account, nil).start!
      Rails.logger.info("[Ai::RagReindexDispatch] account=#{account.id} cron=#{cron} enqueued")
    rescue N8n::RagIndexer::Error, N8n::Limits::LimitError => e
      Rails.logger.info("[Ai::RagReindexDispatch] account=#{config.account_id} cron=#{cron} skipped: #{e.message}")
    rescue StandardError => e
      Rails.logger.error("[Ai::RagReindexDispatch] account=#{config.account_id} cron=#{cron} failed: #{e.class}: #{e.message}")
    end
  end

  private

  def cron_value(config)
    value = config.value.presence || config.default_value
    value.to_h['value'].to_s.strip.downcase
  end

  def enabled_sources?(account_id)
    N8nRagSource.where(account_id: account_id, is_active: true).any? do |source|
      config = source.value.presence || source.default_value
      type = config['source_type'].presence || 'website'
      type != 'file' && config['enabled'] != false && config['reindex_enabled'] != false
    end
  end
end
