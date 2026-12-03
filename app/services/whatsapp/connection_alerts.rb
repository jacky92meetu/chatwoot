# Mirrors personal WhatsApp connection health into the inbox conversations: an
# activity warning is added while the connection needs attention and removed as
# soon as it recovers. Activity messages are visible to agents but never sent to
# the customer, webhooks or notifications.
class Whatsapp::ConnectionAlerts
  MARKER = 'whatsapp_health_alert'.freeze
  LOOKBACK = 14.days
  MAX_CONVERSATIONS = 50
  STATES = %w[connecting disconnected unknown].freeze
  MARKER_QUERY = "(content_attributes #>> '{}')::jsonb ? :marker".freeze

  class << self
    def sync(inbox, health)
      if health.present? && health[:needs_attention]
        create_alerts(inbox, health[:state]) if inbox.personal_whatsapp?
      else
        clear_alerts(inbox)
      end
    rescue StandardError => e
      Rails.logger.warn("[WhatsApp connection] alert sync failed: #{e.class}: #{e.message}")
    end

    private

    def create_alerts(inbox, state)
      conversations = alertable_conversations(inbox).to_a
      return if conversations.empty?

      alerted_ids = alerted_conversation_ids(conversations)
      content = alert_content(inbox.account, state)

      conversations.each do |conversation|
        next if alerted_ids.include?(conversation.id)

        create_alert(conversation, content, state)
      end
    end

    def alertable_conversations(inbox)
      inbox.conversations
           .where(status: Conversation.statuses[:open])
           .where('last_activity_at > ?', LOOKBACK.ago)
           .order(last_activity_at: :desc)
           .limit(MAX_CONVERSATIONS)
    end

    def alerted_conversation_ids(conversations)
      Message.where(conversation_id: conversations.map(&:id))
             .where(MARKER_QUERY, marker: MARKER)
             .pluck(:conversation_id)
             .to_set
    end

    def create_alert(conversation, content, state)
      last_activity_at = conversation.last_activity_at
      updated_at = conversation.updated_at

      message = conversation.messages.create!(
        account_id: conversation.account_id,
        inbox_id: conversation.inbox_id,
        message_type: :activity,
        content: content,
        content_attributes: { MARKER => { 'state' => state.to_s, 'inbox_id' => conversation.inbox_id } }
      )
      # The warning is not conversation activity; keep the inbox ordering intact.
      # rubocop:disable Rails/SkipsModelValidations
      conversation.update_columns(last_activity_at: last_activity_at, updated_at: updated_at)
      # rubocop:enable Rails/SkipsModelValidations
      message
    end

    def clear_alerts(inbox)
      messages = Message.where(inbox_id: inbox.id).where(MARKER_QUERY, marker: MARKER)
      message_ids = messages.pluck(:id)
      return if message_ids.empty?

      messages.destroy_all
      Rails.configuration.dispatcher.dispatch(
        Events::Types::WHATSAPP_CONNECTION_ALERTS_CLEARED,
        Time.zone.now,
        account_id: inbox.account_id,
        inbox_id: inbox.id,
        message_ids: message_ids
      )
    end

    def alert_content(account, state)
      locale = account.locale.presence || I18n.default_locale
      key = "conversations.activity.whatsapp_health.#{state_key(state)}"

      I18n.with_locale(locale) do
        I18n.t(key, default: I18n.t(key, locale: I18n.default_locale))
      end
    end

    def state_key(state)
      STATES.include?(state.to_s) ? state.to_s : 'unknown'
    end
  end
end
