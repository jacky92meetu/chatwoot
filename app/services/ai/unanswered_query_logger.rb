# Persists questions the AI hub could not answer so admins can add knowledge-base sources.
# It must never break the reply flow: every failure is swallowed and logged.
class Ai::UnansweredQueryLogger
  QUESTION_LIMIT = 2000
  NORMALIZED_LIMIT = 500
  SOURCE_LIMIT = 20

  class << self
    # attrs: account_id, question (already PII-scrubbed), reason and optional context.
    def log!(attrs)
      attrs = attrs.to_h.symbolize_keys
      question = attrs[:question].to_s.strip
      return nil if question.blank? || attrs[:account_id].blank?

      return nil if duplicate_gap?(attrs, question)

      create_record(attrs, question)
    rescue StandardError => e
      Rails.logger.warn("[Ai::UnansweredQueryLogger] #{e.class}: #{e.message}")
      nil
    end

    private

    def duplicate_gap?(attrs, question)
      return open_playground_duplicate?(attrs[:account_id], question) if attrs[:origin] == 'playground'

      source_message_id = attrs[:source_message_id].presence
      source_message_id.present? && duplicate?(attrs[:account_id], source_message_id)
    end

    def open_playground_duplicate?(account_id, question)
      AiToolsAiUnansweredQuery.exists?(account_id: account_id, origin: 'playground', status: 'open',
                                   question_normalized: AiToolsAiUnansweredQuery.normalize(question.first(QUESTION_LIMIT)).first(NORMALIZED_LIMIT))
    end

    def duplicate?(account_id, source_message_id)
      AiToolsAiUnansweredQuery.exists?(account_id: account_id, source_message_id: source_message_id)
    end

    def create_record(attrs, question)
      record = AiToolsAiUnansweredQuery.transaction(requires_new: true) do
        AiToolsAiUnansweredQuery.create!(build_attributes(attrs, question))
      end
      Ai::GapAutoFix.enqueue(record)
      record
    rescue ActiveRecord::RecordNotUnique
      nil
    end

    def build_attributes(attrs, question)
      text = question.first(QUESTION_LIMIT)
      {
        account_id: attrs[:account_id],
        question: text,
        question_normalized: AiToolsAiUnansweredQuery.normalize(text).first(NORMALIZED_LIMIT),
        reason: attrs[:reason].to_s,
        cycle_id: AiTools::BillingCycle.current_id(attrs[:account_id])
      }.merge(context_attributes(attrs))
    end

    def context_attributes(attrs)
      {
        conversation_id: attrs[:conversation_id],
        inbox_id: attrs[:inbox_id],
        source_message_id: attrs[:source_message_id].presence,
        origin: attrs[:origin].presence || 'conversation',
        outcome: attrs[:outcome].presence,
        intent: attrs[:intent].presence,
        route: attrs[:route].presence,
        source: attrs[:source].presence,
        model: attrs[:model].presence,
        attempts: attrs[:attempts],
        context_count: attrs[:context_count],
        rag_sources: clean_sources(attrs[:rag_sources]),
        handoff_requested: attrs[:handoff_requested] == true
      }
    end

    def clean_sources(sources)
      Array(sources).compact.map(&:to_s).uniq.first(SOURCE_LIMIT)
    end
  end
end
