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
    return unless N8nTenantRoute.exists?(account_id: account_id, is_active: true)

    if N8n::AiQuota.available?(account_id)
      Ai::HubReplyJob.perform_later(account_id, conversation.display_id, conversation.inbox_id,
                                    message.content, conversation.custom_attributes, message.id)
    else
      send_quota_handoff(account_id, conversation, message.content)
    end
  end

  private

  def send_quota_handoff(account_id, conversation, question)
    cfg = Ai::HubConfig.load(account_id)
    reply = Ai::HubConfig.reply_with_show_name(N8n::AiQuota.exhausted_message(account_id, question), cfg)
    client = Ai::ChatwootClient.new(base_url: cfg[:tenant][:chatwoot_base_url],
                                    bot_token: cfg[:tenant][:bot_api_token],
                                    agent_token: cfg[:tenant][:agent_api_token])
    client.send_message(account_id, conversation.display_id, reply, private: false)
    client.toggle_status(account_id, conversation.display_id, 'open')
  rescue StandardError => e
    Rails.logger.error("[AiReplyListener] quota handoff failed: #{e.class}: #{e.message}")
  end
end
