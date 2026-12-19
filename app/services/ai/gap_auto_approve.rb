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
      return false unless eligible?

      GapFaqWriter.new(@query, user: nil, auto: true).call
      true
    rescue GapFaqWriter::Error, ActiveRecord::ActiveRecordError => e
      Rails.logger.info("[Ai::GapAutoApprove] gap=#{@query.id} not auto-approved: #{e.message}")
      false
    end

    private

    def eligible?
      @query.fix_status == 'ready' && @query.fix_auto && GapFeature.auto_approve_active?(@query.account_id) &&
        @analysis['fix_type'] == 'add_faq' && @analysis['answer_found'] && @analysis['agent_evidence'] &&
        @analysis['confidence'].to_f * 100 >= @settings['autoApproveMinConfidence'].to_i && !daily_cap_reached?
    end

    def daily_cap_reached?
      limit = @settings['autoApproveMaxPerDay'].to_i
      limit.positive? && N8nAiUnansweredQuery.where(account_id: @query.account_id, fix_auto_approved: true)
                                             .where('fix_approved_at >= ?', 1.day.ago).count >= limit
    end
  end
end
