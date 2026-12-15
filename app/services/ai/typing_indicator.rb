# Shows a typing indicator while the AI is generating a reply.
# Chatwoot's typing event powers the web widget/dashboard; managed WhatsApp
# inboxes (Evolution) need a direct presence update because Evolution's
# Chatwoot webhook ignores conversation_typing_on/off events.
class Ai::TypingIndicator
  EVOLUTION_PRESENCE_DELAY_MS = 20_000

  def self.with_typing(account_id:, conversation_id:)
    indicator = new(account_id: account_id, conversation_id: conversation_id)
    indicator.start
    yield
  ensure
    indicator&.stop
  end

  def initialize(account_id:, conversation_id:, chatwoot_client: nil, evolution_client: nil)
    @account_id = account_id
    @conversation_id = conversation_id
    @chatwoot_client = chatwoot_client
    @evolution_client = evolution_client
    @evolution_stopped = true
  end

  def start
    safely('chatwoot on') { chatwoot_client.toggle_typing_status(@account_id, @conversation_id, 'on', is_private: false) }
    safely('evolution composing') { start_evolution_presence }
  end

  def stop
    safely('evolution paused') { stop_evolution_presence }
    safely('chatwoot off') { chatwoot_client.toggle_typing_status(@account_id, @conversation_id, 'off', is_private: false) }
  end

  private

  def chatwoot_client
    @chatwoot_client ||= begin
      cfg = Ai::HubConfig.load(@account_id)
      Ai::ChatwootClient.new(
        base_url: cfg.dig(:tenant, :chatwoot_base_url),
        bot_token: cfg.dig(:tenant, :bot_api_token),
        agent_token: cfg.dig(:tenant, :agent_api_token)
      )
    end
  end

  def evolution_client
    @evolution_client ||= Whatsapp::EvolutionClient.new
  end

  def start_evolution_presence
    target = evolution_target
    return unless target

    @evolution_target = target
    @evolution_stopped = false
    client = evolution_client
    @evolution_thread = Thread.new do
      Thread.current.name = 'ai-typing-presence'
      until @evolution_stopped
        client.send_presence(target[:instance_name], target[:number],
                             presence: 'composing', delay: EVOLUTION_PRESENCE_DELAY_MS)
      end
    rescue StandardError => e
      log_failure('evolution presence loop', e)
    end
  end

  def stop_evolution_presence
    target = @evolution_target
    return unless target

    @evolution_stopped = true
    @evolution_target = nil
    @evolution_thread = nil
    client = evolution_client
    Thread.new do
      client.send_presence(target[:instance_name], target[:number], presence: 'paused', delay: 0)
    rescue StandardError => e
      log_failure('evolution pause', e)
    end
  end

  def evolution_target
    return unless @evolution_client || Whatsapp::EvolutionClient.configured?

    conversation = Conversation.find_by(account_id: @account_id, display_id: @conversation_id)
    return unless conversation

    connection = WhatsappConnection.find_by(account_id: @account_id, inbox_id: conversation.inbox_id)
    return unless connection

    number = evolution_number_for(conversation)
    return if number.blank?

    { instance_name: connection.external_id, number: number }
  rescue StandardError => e
    log_failure('resolve evolution target', e)
    nil
  end

  def evolution_number_for(conversation)
    contact = conversation.contact
    candidates = [
      contact&.identifier,
      conversation.contact_inbox&.source_id,
      contact&.custom_attributes.to_h.values_at('whatsapp_chat_id', 'evolution_whatsapp_chat_id'),
      contact&.phone_number
    ].flatten.compact

    candidates.filter_map { |candidate| normalize_evolution_number(candidate) }.first
  end

  def normalize_evolution_number(value)
    raw = value.to_s.strip.sub(/\Awhatsapp:/i, '')
    return if raw.blank? || raw == 'whatsapp.integration'

    raw.include?('@') ? raw : raw.gsub(/\D/, '').presence
  end

  def safely(stage)
    yield
  rescue StandardError => e
    log_failure(stage, e)
  end

  def log_failure(stage, error)
    Rails.logger.warn(
      "[Ai::TypingIndicator] account=#{@account_id} conv=#{@conversation_id} #{stage} failed: " \
      "#{error.class}: #{error.message}"
    )
  end
end
