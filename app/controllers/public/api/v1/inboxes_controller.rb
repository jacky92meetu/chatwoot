class Public::Api::V1::InboxesController < PublicController
  before_action :set_inbox_channel
  before_action :reject_blocked_whatsapp_chat
  before_action :set_contact_inbox
  before_action :set_conversation

  def show
    @inbox_channel = ::Channel::Api.find_by!(identifier: params[:id])
  end

  private

  def set_inbox_channel
    return if params[:inbox_id].blank?

    @inbox_channel = ::Channel::Api.find_by!(identifier: params[:inbox_id])
  end

  # Personal WhatsApp inboxes can be restricted to selected customers/groups. Returning
  # 204 tells Evolution the delivery was handled without creating a contact,
  # conversation or message for a blocked chat.
  def reject_blocked_whatsapp_chat
    return if @inbox_channel.blank?

    inbox = @inbox_channel.inbox
    return unless inbox.whatsapp_inbound_selected?
    return unless inbox.personal_whatsapp?

    candidates = inbound_chat_candidates
    return if candidates.empty?
    return if candidates.any? { |source_id| inbox.whatsapp_inbound_allowed?(source_id) }

    Rails.logger.info("[WhatsApp inbound filter] blocked inbox=#{inbox.id} chat=#{candidates.first}")
    head :no_content
    false
  end

  def inbound_chat_candidates
    candidates = [params[:source_id], params[:contact_id], params[:identifier], params[:phone_number]]
                 .map { |value| value.to_s.strip }.compact_blank
    if params[:contact_id].present?
      contact = @inbox_channel.inbox.contact_inboxes.find_by(source_id: params[:contact_id])&.contact
      candidates << contact.identifier if contact&.identifier.present?
    end
    candidates.uniq
  end

  def set_contact_inbox
    return if params[:contact_id].blank?

    @contact_inbox = @inbox_channel.inbox.contact_inboxes.find_by!(source_id: params[:contact_id])
  end

  def set_conversation
    return if params[:conversation_id].blank?

    @conversation = if @contact_inbox.hmac_verified?
                      @contact_inbox.contact.conversations.find_by!(display_id: params[:conversation_id])
                    else
                      @contact_inbox.conversations.find_by!(display_id: params[:conversation_id])
                    end
  end
end
