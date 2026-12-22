# Checks whether an open knowledge gap is already covered by an active keyword rule,
# so it can be marked fixed without spending another LLM analysis.
module Ai
  class GapRuleCoverage
    class << self
      def keyword_match?(question, keyword)
        q = question.to_s.downcase
        k = keyword.to_s.downcase
        return false if k.empty?
        return q.include?(k) unless k.match?(/[a-z0-9]/)

        q.match?(/(?<![a-z0-9])#{Regexp.escape(k)}(?![a-z0-9])/)
      end

      def matching_keywords(rule, question)
        Array(rule.keywords).select { |keyword| keyword_match?(question, keyword) }
      end

      # Returns [rule, matched_keywords] for the first active rule matching the question, or nil.
      def rule_for(account_id, question)
        AiToolsAiIntentRule.where(account_id: account_id, is_active: true).order(:id).each do |rule|
          hits = matching_keywords(rule, question)
          return [rule, hits] if hits.any?
        end
        nil
      end

      def mark_covered!(gap, rule, matched_keywords, covered_by_gap_id: nil, auto: false)
        attrs = {
          status: 'resolved',
          resolved_at: Time.current,
          resolved_by_id: nil,
          fix_status: 'approved',
          fix_approved_at: Time.current,
          fix_approved_by_id: nil,
          ai_analysis: gap.ai_analysis.to_h.merge(
            'approved_rule' => rule.name,
            'approved_keywords' => matched_keywords,
            'covered_by_rule' => true,
            'covered_by_gap_id' => covered_by_gap_id
          )
        }
        attrs[:fix_auto_approved] = true if auto
        gap.update!(attrs)
      end
    end
  end
end
