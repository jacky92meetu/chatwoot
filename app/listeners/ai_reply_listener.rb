# Handles the AI reply for hub-enabled accounts directly (no external webhook),
# replacing the old n8n Hub Router webhook that AgentBotListener used to call.
class AiReplyListener < BaseListener
  def message_created(event)
    message = extract_message_and_account(event)[0]
    return unless message&.incoming?
    return if message.private?

    conversation = message.conversation
    return unless conversation&.status == 'pending'

    sender = message.sender
    return if sender&.identifier == 'whatsapp.integration'

    chat_id = sender&.custom_attributes&.values_at('whatsapp_chat_id', 'evolution_whatsapp_chat_id')&.compact&.first.to_s
    return if chat_id == 'whatsapp.integration' || chat_id.end_with?('@g.us')

    account_id = message.account_id
    return unless N8nTenantRoute.where(account_id: account_id, is_active: true).exists?

    Ai::HubReplyJob.perform_later(account_id, conversation.display_id, conversation.inbox_id,
                                  message.content, conversation.custom_attributes)
  end
end
