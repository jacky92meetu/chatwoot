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

    STOP_AFTER_REPEATS = 3

    def self.startable?(record)
      return false unless record
      return false if Ai::Availability.disabled?(record.account_id)
      if record.question_occurrences >= STOP_AFTER_REPEATS
        stop_auto_fix!(record)
        return false
      end
      if record.question_occurrences >= 2 && previous_llm_fix?(record)
        stop_auto_fix!(record, note: LLM_ANALYSIS_STOP_NOTE)
        return false
      end
      return false unless record.analyzable? && GapSettings.for(record.account_id)['autoFix']
      return false if record.conversation_id.present? && !conversation_resolved?(record)
      return true if retry_after_failed_fix?(record)

      !duplicate?(record)
    end

    # A second occurrence means the previous approved fix did not answer the question, so allow another LLM analysis
    # only when the previous fix was created without an LLM analysis (e.g. an existing keyword rule covered it).
    def self.retry_after_failed_fix?(record)
      record.question_occurrences >= 2 && record.previous_approved_fix? && !previous_llm_fix?(record)
    end

    def self.previous_llm_fix?(record)
      AiToolsAiUnansweredQuery.where(account_id: record.account_id, question_normalized: record.question_normalized)
                          .where.not(id: record.id).where(fix_status: 'approved')
                          .where.not(analysed_at: nil).exists?
    end

    LLM_ANALYSIS_STOP_NOTE = 'Auto-fix stopped: LLM analysis was already attempted for this question and the fix did not solve it. Please review manually.'.freeze

    def self.stop_auto_fix!(record, note: nil)
      note ||= "Auto-fix stopped: this question repeated #{STOP_AFTER_REPEATS}+ times and previous fixes did not solve it. Please review manually."
      record.update!(status: 'ignored', fix_status: nil,
                     ai_analysis: record.ai_analysis.to_h.merge('auto_fix_stopped' => true, 'auto_fix_note' => note))
      false
    rescue StandardError => e
      Rails.logger.warn("[Ai::GapAutoFix] stop failed: #{e.class}: #{e.message}")
      false
    end

    # Queues every open gap of the conversation, and refreshes auto suggestions that predate the agents' latest replies.
    def self.conversation_resolved(conversation)
      AiToolsAiUnansweredQuery.where(account_id: conversation.account_id, conversation_id: conversation.display_id, status: 'open').find_each do |record|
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
      AiToolsAiUnansweredQuery.where(account_id: record.account_id, question_normalized: record.question_normalized,
                                 fix_status: ACTIVE_STATUSES).where.not(id: record.id).exists?
    end
  end
end
