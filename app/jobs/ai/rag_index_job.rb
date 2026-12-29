# Runs a RAG re-index for one account on the dedicated ai_rag queue.
class Ai::RagIndexJob < ApplicationJob
  queue_as :ai_rag
  sidekiq_options timeout: 3600

  def perform(account_id, run_id)
    return if skip_if_account_suspended(account_id)

    account = Account.find_by(id: account_id)
    run = AiToolsRagRun.find_by(id: run_id, account_id: account_id)
    return unless account && run

    if skip_if_ai_disabled(account_id)
      if %w[running paused].include?(run.status)
        run.update!(status: 'failed', stage: 'failed', finished_at: Time.current, progress_at: Time.current,
                    error: Ai::Availability::DISABLED_MESSAGE)
      end
      return
    end
    return unless %w[running paused].include?(run.status)

    run.update!(status: 'running', paused_at: nil, pause_reason: nil,
                pending_pages: 0, pending_chunks: 0) if run.status == 'paused'
    Ai::RagIndexer.new(account, run).perform
  end
end
