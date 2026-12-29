# Starts (or refreshes) the auto fix of a resolved conversation's knowledge gaps, now that agents have answered the customer.
class Ai::GapConversationResolvedJob < ApplicationJob
  queue_as :low

  def perform(conversation_id)
    conversation = Conversation.find_by(id: conversation_id)
    return unless conversation&.resolved? && !skip_if_account_suspended(conversation.account_id)
    return if skip_if_ai_disabled(conversation.account_id)

    Ai::GapAutoFix.conversation_resolved(conversation)
  end
end
