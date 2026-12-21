# Human agent replies that followed a knowledge gap in its conversation. They are extra evidence for the gap analysis:
# when the knowledge base has no answer, what the agent told the customer may be the answer.
module Ai
  class GapAgentEvidence
    REPLY_LIMIT = 8
    REPLY_CHARS = 700

    def initialize(query)
      @query = query
    end

    def replies
      @replies ||= scope.order(:id).limit(REPLY_LIMIT).pluck(:id, :content)
    end

    def present?
      replies.any?
    end

    # Changes whenever the agent sends a new reply, so a refresh only runs when there is something new to learn.
    def signature
      return nil unless present?

      Digest::SHA1.hexdigest(replies.map { |id, content| "#{id}:#{content.to_s.length}" }.join('|'))
    end

    def text
      replies.map.with_index(1) { |(_, content), i| "[#{i}] #{content.to_s.squish.truncate(REPLY_CHARS)}" }.join("\n")
    end

    private

    def scope
      return Message.none if conversation.blank?

      Message.where(account_id: @query.account_id, conversation_id: conversation.id, message_type: :outgoing,
                    private: false, sender_type: 'User').where.not(content: [nil, ''])
             .where('id > ?', @query.source_message_id.to_i)
    end

    def conversation
      return if @query.conversation_id.blank?

      @conversation ||= Conversation.find_by(account_id: @query.account_id, display_id: @query.conversation_id)
    end
  end
end
