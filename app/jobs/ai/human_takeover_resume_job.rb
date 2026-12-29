module Ai
  class HumanTakeoverResumeJob < ApplicationJob
    queue_as :low

    def perform(conversation_id, message_id)
      conversation = Conversation.find_by(id: conversation_id)
      return unless conversation && Ai::Availability.enabled?(conversation.account_id)

      Ai::HumanTakeover.new(conversation).return_to_ai!(message_id)
    end
  end
end
