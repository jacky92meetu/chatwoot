# Indexes only the URL source saved by a knowledge gap fix, then hands over to Ai::GapFixIndexJob to
# verify the original question. Other sources are left alone. A full re-index run replaces all website
# and URL docs when it finishes, so this waits while one is running or paused.
class Ai::GapUrlIndexJob < ApplicationJob
  queue_as :low

  START_RETRY = 2.minutes
  MAX_ATTEMPTS = 15

  def perform(query_id, attempt = 0)
    query = AiToolsAiUnansweredQuery.find_by(id: query_id)
    return unless query && query.fix_status == 'approved'
    return if skip_if_account_suspended(query.account_id)
    return if skip_if_ai_disabled(query.account_id)

    if full_run_active?(query.account_id)
      return record_failure(query, 'A full re-index kept running; try the test again later.') if attempt >= MAX_ATTEMPTS

      return self.class.set(wait: START_RETRY).perform_later(query.id, attempt + 1)
    end

    source = gap_url_source(query)
    return record_failure(query, 'The URL source was not found.') unless source

    AiTools::RagReindexQuota.ensure_available!(
      query.account_id, message: 'Not enough AI credits to index this URL. Please top up AI credits and try again.'
    )
    return record_failure(query, 'The URL could not be indexed.') unless Ai::RagIndexer.index_url_source(query.account, source)

    Ai::GapFixIndexJob.perform_later(query.id, index_faq: false)
  rescue StandardError => e
    Rails.logger.warn("[Ai::GapUrlIndexJob] gap=#{query_id} #{e.class}: #{e.message}")
    record_failure(query, e.message) if query
  end

  private

  def full_run_active?(account_id)
    AiToolsRagRun.where(account_id: account_id, status: %w[running paused]).exists?
  end

  def gap_url_source(query)
    id = query.ai_analysis.to_h['approved_source_id']
    id.present? ? AiToolsRagSource.find_by(id: id, account_id: query.account_id) : nil
  end

  def record_failure(query, message)
    verification = { 'passed' => false, 'error' => message.to_s.first(300), 'checked_at' => Time.current.iso8601 }
    query.update!(ai_analysis: query.ai_analysis.to_h.merge('verification' => verification))
  end
end
