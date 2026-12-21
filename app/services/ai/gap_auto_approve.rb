# Approves a freshly analysed knowledge gap fix without an admin, when the account and super admin both enabled it.
# Only FAQ answers learned from human agent replies qualify, and only with enough confidence. Entries stay revertible.
module Ai
  class GapAutoApprove
    def self.call(query)
      new(query).call
    end

    def initialize(query)
      @query = query
      @analysis = query.ai_analysis.to_h
      @settings = GapSettings.for(query.account_id)
    end

    def call
      return false unless base_eligible?

      if faq_eligible?
        GapFaqWriter.new(@query, user: nil, auto: true).call
      elsif keyword_rule_eligible?
        approve_keyword_rule!
      else
        return false
      end
      @query.update!(status: 'resolved', resolved_at: Time.current, resolved_by_id: nil)
      true
    rescue GapFaqWriter::Error, GapIntentFixer::Error, ActiveRecord::ActiveRecordError => e
      Rails.logger.info("[Ai::GapAutoApprove] gap=#{@query.id} not auto-approved: #{e.message}")
      false
    end

    private

    def base_eligible?
      @query.fix_status == 'ready' && @query.fix_auto && GapFeature.auto_approve_active?(@query.account_id) &&
        @analysis['confidence'].to_f * 100 >= @settings['autoApproveMinConfidence'].to_i && !daily_cap_reached?
    end

    def faq_eligible?
      @analysis['fix_type'] == 'add_faq' && @analysis['answer_found'] && @analysis['agent_evidence']
    end

    def keyword_rule_eligible?
      draft = keyword_rule_draft
      return false unless @analysis['fix_type'] == 'add_keyword_rule' && draft.present? && Array(draft['keywords']).any?
      return false if draft['reply'].present? && !@analysis['answer_found']

      true
    end

    def keyword_rule_draft
      draft = @analysis['keyword_rule_draft']
      draft.is_a?(Hash) ? draft : nil
    end

    def approve_keyword_rule!
      draft = keyword_rule_draft
      GapIntentFixer.new(@query, user: nil, keywords: draft['keywords'], name: draft['name'],
                                 description: draft['description'], reply: draft['reply'],
                                 rule_id: draft['target_rule_id'], auto: true).call
    end

    def daily_cap_reached?
      limit = @settings['autoApproveMaxPerDay'].to_i
      limit.positive? && N8nAiUnansweredQuery.where(account_id: @query.account_id, fix_auto_approved: true)
                                             .where('fix_approved_at >= ?', 1.day.ago).count >= limit
    end
  end
end
