# Analyses one knowledge gap with Ai::GapAnalyzer and stores the suggested fix for admin review.
# It never changes the knowledge base. Credits are charged here, only when the analysis produced a FAQ answer or a spoke draft.
class Ai::GapAnalysisJob < ApplicationJob
  queue_as :low
  sidekiq_options timeout: 300

  def perform(query_id, auto = false)
    query = N8nAiUnansweredQuery.find_by(id: query_id)
    return unless query && query.fix_status == 'queued'
    return if skip_if_account_suspended(query.account_id)

    if fix_blocked?(query, auto)
      query.update!(fix_status: nil)
      return
    end

    amount = charge_amount(query)
    ensure_credits!(query, amount)
    query.update!(fix_status: 'analyzing')
    analysis = reused_analysis(query) || Ai::GapAnalyzer.new(query).call
    usable = analysis['faq_answer'].to_s.strip.present? || analysis['spoke_draft'].present? || analysis['keyword_rule_draft'].present?
    charged = usable ? charge!(query, amount) : 0
    kept = query.ai_analysis.to_h.slice('faq_tests', 'draft_tests', 'spoke_tests', 'faq_answers')
    query.update!(ai_analysis: analysis.merge(kept), fix_status: 'ready', analysed_at: Time.current,
                  analysis_cost_usd: query.analysis_cost_usd.to_f + analysis['cost_usd'].to_f,
                  fix_credits_charged: query.fix_credits_charged + charged)
  rescue StandardError => e
    Rails.logger.warn("[Ai::GapAnalysisJob] gap=#{query_id} #{e.class}: #{e.message}")
    query&.update(fix_status: 'failed', ai_analysis: { 'error' => e.message.to_s.first(300) }, analysed_at: Time.current)
  end

  private

  # The same question may have several open gap rows. A suggestion already prepared for one of them is reused without an LLM call,
  # unless an admin gave this row its own data URL.
  def reused_analysis(query)
    return if query.ai_analysis.to_h['data_url'].present?

    sibling = N8nAiUnansweredQuery.where(account_id: query.account_id, question_normalized: query.question_normalized, fix_status: 'ready')
                                  .where.not(id: query.id).order(analysed_at: :desc).detect do |row|
      row.ai_analysis.to_h['faq_answer'].present? || row.ai_analysis.to_h['spoke_draft'].present? || row.ai_analysis.to_h['keyword_rule_draft'].present?
    end
    return unless sibling

    sibling.ai_analysis.to_h.except('verification').merge('reused_from' => sibling.id, 'cost_usd' => 0.0, 'tokens' => { 'in' => 0, 'out' => 0 })
  end

  def charge_amount(query)
    return 0 unless N8n::AiQuota.active?(query.account_id)

    Ai::GapSettings.charge_credits(Ai::GapSettings.for(query.account_id))
  end

  def ensure_credits!(query, amount)
    return if amount.zero?

    status = N8n::AiQuota.status(query.account_id)
    return if status[:unlimited] || status[:remaining].nil? || status[:remaining] >= amount

    raise "Not enough AI credits to analyse this gap (#{amount} required)."
  end

  def charge!(query, amount)
    return 0 if amount.zero?

    result = N8n::AiQuota.consume!(query.account_id, reference: { type: 'N8nAiUnansweredQuery', id: query.id },
                                                     amount: amount, reason: 'knowledge_gap_fix')
    raise "Not enough AI credits to analyse this gap (#{amount} required)." unless result[:ok]

    amount
  end

  def fix_blocked?(query, auto)
    return true unless Ai::GapFeature.fix_enabled?(query.account_id)

    auto && !(Ai::GapSettings.for(query.account_id)['autoFix'] && Ai::GapFeature.auto_fix_enabled?(query.account_id))
  end
end
