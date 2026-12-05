# Analyses one knowledge gap with Ai::GapAnalyzer and stores the suggested fix for admin review.
# It never changes the knowledge base and never charges credits.
class Ai::GapAnalysisJob < ApplicationJob
  queue_as :low
  sidekiq_options timeout: 300

  def perform(query_id, auto = false)
    query = N8nAiUnansweredQuery.find_by(id: query_id)
    return unless query && query.fix_status == 'queued'
    return if skip_if_account_suspended(query.account_id)

    if auto && !Ai::GapSettings.for(query.account_id)['autoFix']
      query.update!(fix_status: nil)
      return
    end

    query.update!(fix_status: 'analyzing')
    analysis = Ai::GapAnalyzer.new(query).call
    query.update!(ai_analysis: analysis, fix_status: 'ready', analysed_at: Time.current,
                  analysis_cost_usd: analysis['cost_usd'])
  rescue StandardError => e
    Rails.logger.warn("[Ai::GapAnalysisJob] gap=#{query_id} #{e.class}: #{e.message}")
    query&.update(fix_status: 'failed', ai_analysis: { 'error' => e.message.to_s.first(300) }, analysed_at: Time.current)
  end
end
