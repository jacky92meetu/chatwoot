module WhatsappConnectionUpdates
  include Events::Types

  def whatsapp_connection_alerts_cleared(event)
    account = Account.find_by(id: event.data[:account_id])
    inbox = Inbox.find_by(id: event.data[:inbox_id])
    message_ids = Array(event.data[:message_ids])
    return if account.blank? || inbox.blank? || message_ids.empty?

    broadcast(account, user_tokens(account, inbox.members), WHATSAPP_CONNECTION_ALERTS_CLEARED, {
                inbox_id: inbox.id,
                message_ids: message_ids
              })
  end

  def whatsapp_connection_updated(event)
    account = Account.find_by(id: event.data[:account_id])
    inbox = Inbox.find_by(id: event.data[:inbox_id])
    return if account.blank? || inbox.blank?

    broadcast(account, user_tokens(account, inbox.members), WHATSAPP_CONNECTION_UPDATED, {
                inbox_id: inbox.id,
                whatsapp_health: event.data[:whatsapp_health],
                notify: event.data[:notify] || false
              })
  end
end
