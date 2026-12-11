module Ai
  class HumanTakeoverResumeJob < ApplicationJob
    queue_as :low

    def perform(conversation_id, message_id)
      conversation = Conversation.find_by(id: conversation_id)
      Ai::HumanTakeover.new(conversation).return_to_ai!(message_id) if conversation
    end
  end
end
