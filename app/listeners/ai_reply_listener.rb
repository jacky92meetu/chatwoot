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

    if N8n::Limits.exceeded?(account_id, 'ai_replies_month')
      send_limit_handoff(account_id, conversation, message.content)
      return
    end

    Ai::HubReplyJob.perform_later(account_id, conversation.display_id, conversation.inbox_id,
                                  message.content, conversation.custom_attributes)
  end

  private

  def send_limit_handoff(account_id, conversation, question)
    cfg = Ai::HubConfig.load(account_id)
    msg = cfg[:messages]['handoff']
    reply = if msg.is_a?(String)
              msg
            elsif msg.is_a?(Hash)
              msg[detect_lang(question)] || msg['en']
            end
    reply = reply.presence ||
            'Our AI assistant has reached its monthly reply limit. A team member will follow up shortly.'
    reply = Ai::HubConfig.reply_with_show_name(reply, cfg)
    client = Ai::ChatwootClient.new(base_url: cfg[:tenant][:chatwoot_base_url],
                                    bot_token: cfg[:tenant][:bot_api_token],
                                    agent_token: cfg[:tenant][:agent_api_token])
    client.send_message(account_id, conversation.display_id, reply, private: false)
    client.toggle_status(account_id, conversation.display_id, 'open')
  rescue StandardError => e
    Rails.logger.error("[AiReplyListener] limit handoff failed: #{e.class}: #{e.message}")
  end

  def detect_lang(text)
    return 'zh' if text.to_s =~ /[\u4e00-\u9fff]/

    text.to_s =~ Ai::HubRouter::MS_REGEX ? 'ms' : 'en'
  end
end
