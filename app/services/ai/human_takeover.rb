# Temporary handoff for Personal WhatsApp inboxes: when the owner (phone) or an agent replies in a direct chat, the AI
# stays quiet for a period. Only a human reply keeps the pause going; it ends on its own, when the conversation goes
# back to pending, or when the resume keyword is sent. Group chats are ignored. The pause itself never changes the
# conversation status; the optional auto-return moves an unassigned open conversation back to pending after the quiet period.
module Ai
  class HumanTakeover
    NAME = 'human_takeover'.freeze
    KEY_PREFIX = 'ai-human-takeover'.freeze
    ECHO_WINDOW = 2.minutes
    DEFAULTS = { 'enabled' => true, 'minutes' => 60, 'keyword' => '/ai', 'auto_return' => false }.freeze
    MINUTES = (1..1440)

    class << self
      # Account default stored by a super admin as the `human_takeover` hub setting.
      def defaults(account_id)
        DEFAULTS.merge(stored(account_id)).then { |values| clean(values) }
      end

      def update!(account_id, attrs)
        values = clean(defaults(account_id).merge(attrs.to_h.stringify_keys.slice(*DEFAULTS.keys)))
        row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: NAME)
        row.assign_attributes(default_value: { 'value' => values }, value: { 'value' => values }, is_active: true,
                              description: 'Temporary AI pause after the owner or an agent replies on Personal WhatsApp.')
        row.save!
        values
      end

      # Inbox values win over the account default. Only Personal WhatsApp inboxes can pause the AI.
      def settings_for(inbox)
        base = defaults(inbox.account_id)
        own = inbox.ai_reply_settings_hash
        enabled = own['human_takeover_enabled']
        merged = base.merge(
          'enabled' => enabled.nil? || enabled == '' ? base['enabled'] : enabled,
          'minutes' => own['human_takeover_minutes'].presence || base['minutes'],
          'keyword' => own['human_takeover_resume_keyword'].presence || base['keyword'],
          'auto_return' => own['human_takeover_auto_return'].to_s.empty? ? base['auto_return'] : own['human_takeover_auto_return']
        )
        clean(merged).tap { |values| values['enabled'] &&= inbox.personal_whatsapp? }
      end

      def log_pause!(conversation, minutes:)
        ::Conversations::ActivityMessageJob.perform_later(
          conversation,
          account_id: conversation.account_id,
          inbox_id: conversation.inbox_id,
          message_type: :activity,
          content: "AI replies paused after a human reply for #{minutes} minute(s).",
          content_attributes: { activity: { type: 'ai_paused', minutes: minutes } }
        )
      end

      def log_assignment!(conversation, actor_name: nil, reason: nil)
        content = case reason
                  when :automatic then 'Conversation automatically assigned back to AI after the pause period.'
                  when :resume_keyword then 'Conversation assigned back to AI by resume keyword.'
                  else
                    actor_name.present? ? "Conversation assigned back to AI by #{actor_name}." : 'Conversation assigned back to AI.'
                  end
        ::Conversations::ActivityMessageJob.perform_later(
          conversation,
          account_id: conversation.account_id,
          inbox_id: conversation.inbox_id,
          message_type: :activity,
          content: content,
          content_attributes: { activity: { type: 'assigned_to_ai' } }
        )
      end

      private

      def stored(account_id)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME)
        value = row && (row.value.presence || row.default_value)
        raw = value.is_a?(Hash) ? value['value'] : nil
        raw.is_a?(Hash) ? raw.slice(*DEFAULTS.keys) : {}
      end

      def clean(values)
        {
          'enabled' => ActiveModel::Type::Boolean.new.cast(values['enabled']) == true,
          'minutes' => (values['minutes'].to_s.strip.empty? ? DEFAULTS['minutes'] : values['minutes'].to_i).clamp(MINUTES.min, MINUTES.max),
          'keyword' => values['keyword'].to_s.strip.presence || DEFAULTS['keyword'],
          'auto_return' => ActiveModel::Type::Boolean.new.cast(values['auto_return']) == true
        }
      end
    end

    def initialize(conversation)
      @conversation = conversation
    end

    def settings
      @settings ||= self.class.settings_for(@conversation.inbox)
    end

    def active?
      return false unless settings['enabled']

      !!::Redis::Alfred.exists?(key)
    rescue StandardError => e
      Rails.logger.warn("[Ai::HumanTakeover] could not read pause: #{e.class}: #{e.message}")
      false
    end

    def pause!
      ::Redis::Alfred.set(key, true, ex: settings['minutes'].minutes.to_i)
    rescue StandardError => e
      Rails.logger.warn("[Ai::HumanTakeover] could not pause: #{e.class}: #{e.message}")
    end

    def clear!
      ::Redis::Alfred.delete(key)
    rescue StandardError => e
      Rails.logger.warn("[Ai::HumanTakeover] could not clear pause: #{e.class}: #{e.message}")
    end

    # Handles an outgoing message: pauses the AI, or resumes it when the text is the resume keyword.
    # Returns true when the message was a human reply that this feature consumed.
    def record_reply(message)
      return false unless settings['enabled'] && !group? && human_reply?(message)

      if message.content.to_s.strip.casecmp?(settings['keyword'])
        resume!
      else
        return false if @conversation.assignee_id.present?

        pause!
        self.class.log_pause!(@conversation, minutes: settings['minutes'])
        schedule_return(message)
      end
      true
    end

    # Resume keyword: clear the pause and force the conversation back to the AI.
    def resume!
      clear!
      return false unless AiTools::AiQuota.available?(@conversation.account_id)

      attrs = { status: :pending, assignee_id: nil }
      attrs[:custom_attributes] = @conversation.custom_attributes.to_h.merge('pending_handoff' => false)
      @conversation.update!(attrs)
      self.class.log_assignment!(@conversation, reason: :resume_keyword)
    end

    def resume_keyword?(text)
      return false unless settings['enabled'] && !group?

      keyword = settings['keyword'].to_s.strip
      keyword.present? && text.to_s.strip.casecmp?(keyword)
    end

    # Runs after the quiet period: an open or pending conversation with unanswered customer message goes back to the AI.
    def return_to_ai!(message_id)
      return false unless settings['enabled'] && settings['auto_return'] && !group?
      return false if @conversation.assignee_id.present?
      return false unless %w[open pending].include?(@conversation.status) &&
                          ::Redis::Alfred.get(last_key).to_s == message_id.to_s
      return false unless AiTools::AiQuota.available?(@conversation.account_id)

      @conversation.update!(status: :pending, assignee_id: nil)
      clear!
      self.class.log_assignment!(@conversation, reason: :automatic)
      message = unanswered_customer_message
      enqueue_ai_reply!(message) if message
      true
    end

    # Latest customer message when no human (owner/agent) replied after it.
    def unanswered_customer_message
      recent = @conversation.messages.where(private: false, message_type: %i[incoming outgoing])
                         .reorder(created_at: :desc, id: :desc).limit(100).to_a
      latest = recent.find { |message| customer_message?(message) }
      return nil unless latest

      newer = recent.take_while do |message|
        message.created_at > latest.created_at ||
          (message.created_at == latest.created_at && message.id > latest.id)
      end
      newer.none? { |message| human_reply?(message) } ? latest : nil
    end

    def enqueue_ai_reply!(message)
      return if message.content.blank?

      inbox = @conversation.inbox
      return if inbox.ai_reply_in_direct? == false

      if inbox.ai_reply_keyword_match?(message.content)
        Ai::ReplySession.new(@conversation).activate! if inbox.ai_reply_followup_after_keyword?
      elsif !(inbox.ai_reply_followup_after_keyword? && Ai::ReplySession.new(@conversation).active?)
        return
      end

      customer_phone = Ai::CustomerPhone.for(message: message, conversation: @conversation)
      Ai::HubReplyJob.perform_later(@conversation.account_id, @conversation.display_id, @conversation.inbox_id,
                                    message.content, @conversation.custom_attributes, message.id, customer_phone)
    end

    # In Personal WhatsApp, inbound customer messages arrive as outgoing messages from the account's service user.
    def customer_message?(message)
      return false if message.private?
      return true if message.incoming?

      service_user_message?(message)
    end

    def service_user_message?(message)
      sender = message.sender
      sender.is_a?(User) && sender.email == Whatsapp::ServiceUser.email_for(@conversation.account)
    end

    def group?
      contact = @conversation.contact
      [contact&.identifier, contact&.phone_number, @conversation.contact_inbox&.source_id,
       *contact&.custom_attributes.to_h.values_at('whatsapp_chat_id', 'evolution_whatsapp_chat_id')]
        .any? { |value| value.to_s.end_with?('@g.us') }
    end

    private

    def human_reply?(message)
      return false if message.private? || ai_message?(message) || service_user_message?(message)

      message.sender.is_a?(User) || (message.content_attributes.to_h['external_echo'].present? && !ai_echo?(message))
    end

    def ai_message?(message)
      message.content_attributes.to_h['ai_generated'].present? || %w[AgentBot Captain::Assistant].include?(message.sender_type.to_s)
    end

    # Some providers echo API-sent messages back; those must not look like the owner replying.
    def ai_echo?(message)
      return false if message.content.blank?

      @conversation.messages.outgoing.where('created_at > ?', ECHO_WINDOW.ago).where.not(id: message.id)
                   .where(content: message.content).any? { |recent| recent.content_attributes.to_h['ai_generated'].present? }
    end

    def schedule_return(message)
      return unless settings['auto_return']

      ::Redis::Alfred.set(last_key, message.id, ex: (settings['minutes'] + 10).minutes.to_i)
      Ai::HumanTakeoverResumeJob.set(wait: settings['minutes'].minutes + 5.seconds).perform_later(@conversation.id, message.id)
    end

    def last_key
      "#{key}:last"
    end

    def key
      "#{KEY_PREFIX}:#{@conversation.account_id}:#{@conversation.id}"
    end
  end
end
