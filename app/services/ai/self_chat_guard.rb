# Allows the Personal WhatsApp number to trigger the AI from its own
# "message yourself" chat. It intentionally accepts only @bot messages and
# rejects AI/echo/agent messages so the reply cannot create a loop.
class Ai::SelfChatGuard
  KEY_PREFIX = 'ai-self-chat-trigger'.freeze
  TTL = 60
  AI_SENDERS = %w[AgentBot Captain::Assistant].freeze

  def initialize(message)
    @message = message
    @conversation = message&.conversation
    @inbox = @conversation&.inbox
  end

  def eligible?
    return false unless supported_inbox?
    return false unless trigger_message?
    return group_trigger? if group_chat?

    same_number?
  end

  # Atomically claims one self-chat trigger. Returns false for duplicate
  # webhook deliveries or when Redis is unavailable.
  def claim!
    key = "#{KEY_PREFIX}:#{@conversation.id}:#{@message.source_id.presence || @message.id}"
    !!::Redis::Alfred.set(key, true, nx: true, ex: TTL)
  rescue StandardError => e
    Rails.logger.warn("[Ai::SelfChatGuard] could not claim trigger: #{e.class}: #{e.message}")
    false
  end

  private

  def supported_inbox?
    @inbox&.personal_whatsapp? && @inbox.ai_reply_to_self?
  end

  def trigger_message?
    return false if @message.private? || generated_by_ai? || agent_authored?
    return false unless @message.incoming? || @message.outgoing? || @message.content_attributes.to_h['external_echo'].present?
    return true if followup_active? || quoted_ai_reply_in_group?

    bot_mentioned?
  end

  def followup_active?
    return false if group_chat?

    @inbox.ai_reply_followup_after_keyword? && Ai::ReplySession.new(@conversation).active?
  end

  def quoted_ai_reply_in_group?
    group_chat? && @inbox.ai_reply_followup_after_keyword? && Ai::QuotedAiReply.call(@message)
  end

  def generated_by_ai?
    @message.content_attributes.to_h['ai_generated'].present? ||
      AI_SENDERS.include?(@message.sender_type.to_s)
  end

  # Messages sent by a Chatwoot agent/owner from the dashboard are human replies, not self-chat triggers.
  def agent_authored?
    sender = @message.sender
    sender.is_a?(User) && sender.email != Whatsapp::ServiceUser.email_for(@conversation.account)
  end

  def bot_mentioned?
    @message.content.to_s.scan(/[A-Za-z0-9_@]+/).any? do |token|
      token.start_with?('@') && token.delete_prefix('@').casecmp?('bot')
    end
  end

  def group_chat?
    phone_candidates.any? { |value| value.to_s.end_with?('@g.us') }
  end

  # Own-number group messages arrive as outgoing messages in Chatwoot. They
  # are valid self-chat triggers only for allowlisted groups; normal incoming
  # group messages continue through the listener without this branch.
  def group_trigger?
    return false unless @message.outgoing?

    group_id = phone_candidates.find { |value| value.to_s.end_with?('@g.us') }
    @inbox.ai_reply_group_allowed?(group_id)
  end

  def same_number?
    return false if own_phone.blank?

    own = normalized_phone(own_phone)
    phone_candidates.any? { |value| normalized_phone(value) == own }
  end

  def phone_candidates
    @phone_candidates ||= [
      chat_id,
      sender_phone,
      @conversation.contact&.phone_number,
      @conversation.contact&.identifier,
      @conversation.contact_inbox&.source_id
    ].compact
  end

  def sender_phone
    sender = @message.sender
    sender.phone_number if sender.respond_to?(:phone_number)
  end

  def chat_id
    sender = @message.sender
    return unless sender.respond_to?(:custom_attributes)

    sender.custom_attributes&.values_at('whatsapp_chat_id', 'evolution_whatsapp_chat_id')&.compact&.first
  end

  def own_phone
    @own_phone ||= @inbox.personal_whatsapp_phone_number
  end

  def normalized_phone(value)
    value.to_s.split('@').first.to_s.split(':').first.gsub(/\D/, '')
  end
end
