# Analyses one knowledge gap with Ai::GapAnalyzer and stores the suggested fix for admin review.
# It never changes the knowledge base. A configured per-click charge is consumed when the analysis runs.
class Ai::GapAnalysisJob < ApplicationJob
  queue_as :low
  sidekiq_options timeout: 300

  def perform(query_id, auto = false)
    query = AiToolsAiUnansweredQuery.find_by(id: query_id)
    return unless query && query.fix_status == 'queued'
    return if skip_if_account_suspended(query.account_id)
    if skip_if_ai_disabled(query.account_id, label: 'Ai::GapAnalysisJob')
      query.update(fix_status: nil) if query.fix_status == 'queued'
      return
    end

    if fix_blocked?(query, auto)
      query.update!(fix_status: nil)
      return
    end

    if auto && query.question_occurrences >= Ai::GapAutoFix::STOP_AFTER_REPEATS
      Ai::GapAutoFix.stop_auto_fix!(query)
      return
    end

    if auto && query.question_occurrences >= 2 && Ai::GapAutoFix.previous_llm_fix?(query)
      Ai::GapAutoFix.stop_auto_fix!(query, note: Ai::GapAutoFix::LLM_ANALYSIS_STOP_NOTE)
      return
    end

    unless Ai::GapAutoFix.retry_after_failed_fix?(query)
      coverage = Ai::GapRuleCoverage.rule_for(query.account_id, query.question)
      if coverage
        rule, hits = coverage
        Ai::GapRuleCoverage.mark_covered!(query, rule, hits, auto: auto)
        return
      end
    end

    amount = suggestion_amount(query)
    ensure_credits!(query, amount)
    query.update!(fix_status: 'analyzing')
    analysis = reused_analysis(query) || Ai::GapAnalyzer.new(query).call
    charge_suggestion!(query, amount)
    kept = query.ai_analysis.to_h.slice('faq_tests', 'draft_tests', 'spoke_tests', 'faq_answers')
    # Suggestion charges are action charges (`gap_suggest`), not approval credits.
    query.update!(ai_analysis: analysis.merge(kept), fix_status: 'ready', analysed_at: Time.current,
                  cycle_id: query.cycle_id || AiTools::BillingCycle.current_id(query.account_id),
                  agent_reply_signature: analysis['agent_reply_signature'],
                  analysis_cost_usd: query.analysis_cost_usd.to_f + analysis['cost_usd'].to_f)
    Ai::GapAutoApprove.call(query) if auto
  rescue StandardError => e
    Rails.logger.warn("[Ai::GapAnalysisJob] gap=#{query_id} #{e.class}: #{e.message}")
    query&.update(fix_status: 'failed', ai_analysis: { 'error' => e.message.to_s.first(300) }, analysed_at: Time.current)
  end

  private

  # The same question may have several open gap rows. A suggestion already prepared for one of them is reused without an LLM call,
  # unless an admin gave this row its own data URL.
  def reused_analysis(query)
    return if query.ai_analysis.to_h['data_url'].present? || Ai::GapAgentEvidence.new(query).present?

    sibling = AiToolsAiUnansweredQuery.where(account_id: query.account_id, question_normalized: query.question_normalized, fix_status: 'ready')
                                  .where.not(id: query.id).order(analysed_at: :desc).detect do |row|
      row.ai_analysis.to_h['faq_answer'].present? || row.ai_analysis.to_h['spoke_draft'].present? || row.ai_analysis.to_h['keyword_rule_draft'].present?
    end
    return unless sibling

    sibling.ai_analysis.to_h.except('verification').merge('reused_from' => sibling.id, 'cost_usd' => 0.0, 'tokens' => { 'in' => 0, 'out' => 0 })
  end

  def suggestion_amount(query)
    Ai::ActionCharges.amount_for(query.account_id, 'gap_suggest')
  end

  def ensure_credits!(query, amount)
    Ai::ActionCharges.ensure_credits!(query.account_id, amount: amount)
  end

  def charge_suggestion!(query, amount)
    return 0 if amount.zero?

    Ai::ActionCharges.charge!(query.account_id, 'gap_suggest')
  end

  def fix_blocked?(query, auto)
    return true unless Ai::GapFeature.fix_enabled?(query.account_id)

    auto && !(Ai::GapSettings.for(query.account_id)['autoFix'] && Ai::GapFeature.auto_fix_enabled?(query.account_id))
  end
end
