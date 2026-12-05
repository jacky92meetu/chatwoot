# Embeds an approved knowledge gap FAQ (skipped for URL fixes, which Ai::GapUrlIndexJob re-indexes), then replays the original question through the
# production routing (dry run, nothing is sent) to verify the AI can now answer it.
class Ai::GapFixIndexJob < ApplicationJob
  queue_as :low
  sidekiq_options timeout: 600

  def perform(query_id, index_faq = true)
    query = N8nAiUnansweredQuery.find_by(id: query_id)
    return unless query && query.fix_status == 'approved'
    return if skip_if_account_suspended(query.account_id)

    index_faq_source(query) if index_faq
    record_verification(query, verify(query))
  rescue StandardError => e
    Rails.logger.warn("[Ai::GapFixIndexJob] gap=#{query_id} #{e.class}: #{e.message}")
    record_verification(query, { 'passed' => false, 'error' => e.message.to_s.first(300) }) if query
  end

  private

  def index_faq_source(query)
    source = N8nHubConfig.find_by(account_id: query.account_id, config_type: 'rag_site', name: Ai::GapFaqWriter::SOURCE_NAME)
    raise 'The FAQ source was not found' unless source

    Ai::RagIndexer.index_file(query.account, source, force: true)
  end

  def verify(query)
    router = Ai::HubRouter.new(account_id: query.account_id, conversation_id: "gap-verify-#{query.id}", inbox_id: nil,
                               question: query.question, custom_attributes: {}, history: [], dry_run: true)
    result = router.call
    passed = router.unanswered.blank? && result[:handoff] != true && result[:source].to_s.in?(%w[n8n-rag cache])
    { 'passed' => passed, 'source' => result[:source], 'reply' => result[:reply].to_s.first(400) }
  end

  def record_verification(query, verification)
    verification = verification.merge('checked_at' => Time.current.iso8601)
    attrs = { ai_analysis: query.ai_analysis.to_h.merge('verification' => verification) }
    if verification['passed']
      attrs.merge!(status: 'resolved', resolved_at: Time.current, resolved_by_id: query.fix_approved_by_id)
      resolve_duplicates(query)
    end
    query.update!(attrs)
  end

  def resolve_duplicates(query)
    N8nAiUnansweredQuery.where(account_id: query.account_id, question_normalized: query.question_normalized, status: 'open')
                        .where.not(id: query.id)
                        .update_all(status: 'resolved', resolved_at: Time.current, resolved_by_id: query.fix_approved_by_id)
  end
end
