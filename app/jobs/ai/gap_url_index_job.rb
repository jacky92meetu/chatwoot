# Re-indexes the knowledge base after a knowledge gap fix saved a URL source, then hands over to
# Ai::GapFixIndexJob to verify the original question. The re-index is account-wide, so it waits
# while another run is active, inside the minimum interval, or paused for credits.
class Ai::GapUrlIndexJob < ApplicationJob
  queue_as :low

  START_RETRY = 5.minutes
  POLL_EVERY = 1.minute
  MAX_START_ATTEMPTS = 12
  MAX_POLLS = 60

  def perform(query_id, run_id = nil, attempt = 0)
    query = N8nAiUnansweredQuery.find_by(id: query_id)
    return unless query && query.fix_status == 'approved'
    return if skip_if_account_suspended(query.account_id)

    run_id ? wait_for_run(query, run_id, attempt) : start_run(query, attempt)
  rescue StandardError => e
    Rails.logger.warn("[Ai::GapUrlIndexJob] gap=#{query_id} #{e.class}: #{e.message}")
    record_failure(query, e.message) if query
  end

  private

  def start_run(query, attempt)
    run = N8n::RagIndexer.new(query.account, nil).start!
    self.class.set(wait: POLL_EVERY).perform_later(query.id, run.id, 0)
  rescue N8n::RagIndexer::Error, N8n::Limits::LimitError => e
    return record_failure(query, e.message) if attempt >= MAX_START_ATTEMPTS

    self.class.set(wait: START_RETRY).perform_later(query.id, nil, attempt + 1)
  end

  def wait_for_run(query, run_id, polls)
    run = N8nRagRun.find_by(id: run_id, account_id: query.account_id)
    return record_failure(query, 'The re-index run was not found.') unless run

    if %w[running paused].include?(run.status)
      return record_failure(query, 'The re-index did not finish in time.') if polls >= MAX_POLLS

      self.class.set(wait: POLL_EVERY).perform_later(query.id, run.id, polls + 1)
    elsif run.status == 'success'
      Ai::GapFixIndexJob.perform_later(query.id, false)
    else
      record_failure(query, run.error.presence || 'The re-index failed.')
    end
  end

  def record_failure(query, message)
    verification = { 'passed' => false, 'error' => message.to_s.first(300), 'checked_at' => Time.current.iso8601 }
    query.update!(ai_analysis: query.ai_analysis.to_h.merge('verification' => verification))
  end
end
