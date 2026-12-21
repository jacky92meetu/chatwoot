# Queues analysis for a newly recorded knowledge gap when the account enabled auto-analysis.
# It must never break gap logging, so every failure is swallowed.
module Ai
  class GapAutoFix
    ACTIVE_STATUSES = %w[queued analyzing ready approved].freeze

    # Conversation gaps wait until the conversation is resolved, so the agents' replies can be used; playground gaps start at once.
    def self.enqueue(record)
      return false unless startable?(record)

      record.queue_analysis!(auto: true)
    rescue StandardError => e
      Rails.logger.warn("[Ai::GapAutoFix] #{e.class}: #{e.message}")
      false
    end

    def self.startable?(record)
      return false unless record&.analyzable? && GapSettings.for(record.account_id)['autoFix']
      return false if record.conversation_id.present? && !conversation_resolved?(record)

      !duplicate?(record)
    end

    # Queues every open gap of the conversation, and refreshes auto suggestions that predate the agents' latest replies.
    def self.conversation_resolved(conversation)
      N8nAiUnansweredQuery.where(account_id: conversation.account_id, conversation_id: conversation.display_id, status: 'open').find_each do |record|
        refresh(record) || enqueue(record)
      end
    end

    # A pending auto suggestion is analysed again when the agent replied since it was made; approved or rejected fixes are never reopened.
    def self.refresh(record)
      return false unless record.fix_status == 'ready' && record.fix_auto

      signature = GapAgentEvidence.new(record).signature
      return false if signature.blank? || signature == record.agent_reply_signature

      record.queue_analysis!(auto: true)
    end

    def self.conversation_resolved?(record)
      Conversation.where(account_id: record.account_id, display_id: record.conversation_id).pick(:status) == 'resolved'
    end

    def self.duplicate?(record)
      N8nAiUnansweredQuery.where(account_id: record.account_id, question_normalized: record.question_normalized,
                                 fix_status: ACTIVE_STATUSES).where.not(id: record.id).exists?
    end
  end
end
