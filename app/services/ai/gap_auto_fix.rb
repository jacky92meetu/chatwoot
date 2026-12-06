# Queues analysis for a newly recorded knowledge gap when the account enabled auto-analysis.
# It must never break gap logging, so every failure is swallowed.
module Ai
  class GapAutoFix
    ACTIVE_STATUSES = %w[queued analyzing ready approved].freeze

    def self.enqueue(record)
      return false unless record&.analyzable?

      settings = GapSettings.for(record.account_id)
      return false unless settings['autoFix']
      return false if duplicate?(record)

      record.queue_analysis!(auto: true)
    rescue StandardError => e
      Rails.logger.warn("[Ai::GapAutoFix] #{e.class}: #{e.message}")
      false
    end

    def self.duplicate?(record)
      N8nAiUnansweredQuery.where(account_id: record.account_id, question_normalized: record.question_normalized,
                                 fix_status: ACTIVE_STATUSES).where.not(id: record.id).exists?
    end
  end
end
