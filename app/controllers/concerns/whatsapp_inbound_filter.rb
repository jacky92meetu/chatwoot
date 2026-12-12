# Blocks WhatsApp contact/conversation/message creation for chats that are not on
# a personal WhatsApp inbox's inbound allowlist. Used by the account API path
# that Evolution's Chatwoot integration calls.
module WhatsappInboundFilter
  private

  def reject_blocked_whatsapp_inbound(inbox, chat_ids)
    return unless inbox && inbox.whatsapp_inbound_selected? && inbox.personal_whatsapp?

    candidates = Array(chat_ids).map { |value| value.to_s.strip }.compact_blank.uniq
    return if candidates.empty?
    return if candidates.any? { |chat_id| inbox.whatsapp_inbound_allowed?(chat_id) }

    Rails.logger.info("[WhatsApp inbound filter] blocked inbox=#{inbox.id} chat=#{candidates.first}")
    head :no_content
  end
end
