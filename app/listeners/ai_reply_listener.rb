# Handles the AI reply for hub-enabled accounts directly (no external webhook),
# replacing the old AITOOLS Hub Router webhook that AgentBotListener used to call.
class AiReplyListener < BaseListener
  def message_created(event)
    message = extract_message_and_account(event)[0]
    guard = Ai::SelfChatGuard.new(message)
    self_chat = guard.eligible?
    if message&.outgoing? && !self_chat
      return record_human_reply(message) if message && Ai::Availability.enabled?(message.account_id)

      return
    end

    return unless message&.incoming? || self_chat
    return if Ai::Availability.disabled?(message.account_id)
    return if message.private?
    return if message.content_attributes.to_h['ai_generated'].present?

    conversation = message.conversation
    return unless conversation
    return if conversation.account.suspended?

    if message.incoming? && !message.private?
      takeover = Ai::HumanTakeover.new(conversation)
      if takeover.resume_keyword?(message.content)
        takeover.resume!
        return
      end
    end

    return if self_chat && conversation.assignee_id.present?
    return unless conversation.status == 'pending'

    return if Ai::HumanTakeover.new(conversation).active?

    sender = message.sender
    return if sender.respond_to?(:identifier) && sender.identifier == 'whatsapp.integration'

    chat_id = if sender.respond_to?(:custom_attributes)
                sender.custom_attributes&.values_at('whatsapp_chat_id', 'evolution_whatsapp_chat_id')&.compact&.first.to_s
              else
                ''
              end
    chat_id = conversation.contact&.identifier.to_s if chat_id.blank?
    return if chat_id == 'whatsapp.integration'

    inbox = conversation.inbox
    return unless ai_reply_allowed?(inbox, chat_id, message, conversation)

    account_id = message.account_id
    return unless AiToolsTenantRoute.exists?(account_id: account_id, is_active: true)
    return if self_chat && !guard.claim!

    if AiTools::AiQuota.available?(account_id)
      customer_phone = Ai::CustomerPhone.for(message: message, conversation: conversation)
      Ai::HubReplyJob.perform_later(account_id, conversation.display_id, conversation.inbox_id,
                                    message.content, conversation.custom_attributes, message.id, customer_phone)
    else
      send_quota_handoff(account_id, conversation, message.content, message.id, quote_reply: inbox.ai_reply_quote?)
    end
  end

  # Going back to pending hands the conversation to the AI again right away.
  def conversation_status_changed(event)
    conversation = extract_conversation_and_account(event)[0]
    Ai::HumanTakeover.new(conversation).clear! if conversation&.pending?
  end

  def conversation_resolved(event)
    conversation = extract_conversation_and_account(event)[0]
    Ai::GapConversationResolvedJob.perform_later(conversation.id)
  end

  private

  def record_human_reply(message)
    conversation = message.conversation
    Ai::HumanTakeover.new(conversation).record_reply(message) if conversation
    Ai::GapConversationResolvedJob.perform_later(conversation.id) if conversation&.resolved? && message.sender_type == 'User'
  end

  def ai_reply_allowed?(inbox, chat_id, message, conversation)
    content = message.content
    if chat_id.end_with?('@g.us')
      return false unless inbox.ai_reply_group_allowed?(chat_id)
      return true if inbox.ai_reply_followup_after_keyword? && Ai::QuotedAiReply.call(message)
      return false if inbox.ai_reply_settings_hash['keyword'].blank?

      return inbox.ai_reply_keyword_match?(content)
    end

    return false if inbox.ai_reply_in_direct? == false

    keyword_matched = inbox.ai_reply_keyword_match?(content)
    if keyword_matched
      activate_followup_session(inbox, conversation)
      return true
    end

    inbox.ai_reply_followup_after_keyword? && Ai::ReplySession.new(conversation).active?
  end

  def activate_followup_session(inbox, conversation)
    return unless inbox.ai_reply_followup_after_keyword?
    return if inbox.ai_reply_settings_hash['keyword'].blank?

    Ai::ReplySession.new(conversation).activate!
  end

  def send_quota_handoff(account_id, conversation, question, source_message_id = nil, quote_reply: false)
    cfg = Ai::HubConfig.load(account_id)
    reply = Ai::HubConfig.reply_with_show_name(AiTools::AiQuota.exhausted_message(account_id, question), cfg)
    client = Ai::ChatwootClient.new(base_url: cfg[:tenant][:chatwoot_base_url],
                                    bot_token: cfg[:tenant][:bot_api_token],
                                    agent_token: cfg[:tenant][:agent_api_token])
    client.send_message(account_id, conversation.display_id, reply, private: false, in_reply_to: quote_reply ? source_message_id : nil)
    client.toggle_status(account_id, conversation.display_id, 'open')
  rescue StandardError => e
    Rails.logger.error("[AiReplyListener] quota handoff failed: #{e.class}: #{e.message}")
  end
end
