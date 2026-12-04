class Whatsapp::EvolutionProvisioner
  def initialize(account)
    @account = account
  end

  def connections
    records.map { |record| serialize(record) }
  end

  def create(label:, phone_number: nil)
    instance_name = Whatsapp::InstanceName.build(@account.id, label)
    inbox = nil
    record = nil

    inbox = Whatsapp::InboxProvisioner.new(
      account: @account,
      label: label,
      instance_name: instance_name
    ).perform

    created = client.create_instance(instance_payload(instance_name, inbox))
    qr = client.extract_qr(created)
    qr ||= client.connect_instance(instance_name)
    info = client.instance_info(instance_name)
    status = info[:status] || 'connecting'
    detected_phone = info[:phone_number].presence || phone_number.presence

    record = WhatsappConnection.create!(
      account_id: @account.id,
      inbox_id: inbox.id,
      inbox_name: inbox.name,
      inbox_identifier: inbox.channel.identifier,
      external_id: instance_name,
      phone_number: detected_phone,
      status: status,
      metadata: {}
    )

    [inbox, record, qr]
  rescue StandardError
    client.delete_instance(instance_name) if instance_name.present?
    inbox&.destroy!
    record&.destroy!
    raise
  end

  def connection_data(connection_id)
    record = find(connection_id)
    sync_inbox_webhook(record)
    qr = client.connect_instance(record.external_id)
    info = client.instance_info(record.external_id)
    status = info[:status] || record.status
    detected_phone = info[:phone_number].presence
    updates = {}
    updates[:status] = status if status.present? && status != record.status
    updates[:phone_number] = detected_phone if detected_phone.present? && detected_phone != record.phone_number
    record.update!(updates) if updates.any?
    { 'connection' => serialize(record), 'qr' => qr, 'status' => status }
  end

  def reconnect(connection_id)
    record = find(connection_id)
    ensure_instance(record)
    connection_data(connection_id)
  end

  def reconnect_inbox(inbox)
    record = WhatsappConnection.find_by(account_id: @account.id, inbox_id: inbox.id)
    return reconnect(record.id) if record

    instance_name = Whatsapp::InstanceName.build(@account.id, inbox.name)
    created = client.create_instance(instance_payload(instance_name, inbox))
    qr = client.extract_qr(created)
    qr ||= client.connect_instance(instance_name)
    info = client.instance_info(instance_name)
    status = info[:status] || 'connecting'
    record = WhatsappConnection.create!(
      account_id: @account.id,
      inbox_id: inbox.id,
      inbox_name: inbox.name,
      inbox_identifier: inbox.channel.identifier,
      external_id: instance_name,
      phone_number: info[:phone_number].presence,
      status: status,
      metadata: {}
    )
    { 'connection' => serialize(record), 'qr' => qr, 'status' => status }
  rescue StandardError
    client.delete_instance(instance_name) if instance_name.present?
    raise
  end

  def disconnect(connection_id)
    record = find(connection_id)
    client.delete_instance(record.external_id)
    record.update!(status: 'disconnected')
    { 'connection' => serialize(record), 'qr' => nil, 'status' => 'disconnected' }
  end

  def destroy(connection_id)
    record = find(connection_id)
    client.delete_instance(record.external_id)
    record.destroy!
    true
  end

  def destroy_for_inbox(inbox_id)
    record = WhatsappConnection.find_by(inbox_id: inbox_id)
    return false unless record

    client.delete_instance(record.external_id)
    record.destroy!
    true
  rescue Whatsapp::EvolutionClient::Error => e
    Rails.logger.warn("Evolution cleanup failed for inbox #{inbox_id}: #{e.message}")
    false
  end

  def sync_inbox(inbox)
    return if @account.suspended?

    record = WhatsappConnection.find_by(inbox_id: inbox.id)
    return unless record

    record.update!(inbox_name: inbox.name, inbox_identifier: inbox.channel.identifier)
    sync_inbox_webhook(record)
    client.set_chatwoot(record.external_id, chatwoot_payload(inbox.name))
  rescue Whatsapp::EvolutionClient::Error => e
    Rails.logger.warn("Evolution inbox sync failed for inbox #{inbox.id}: #{e.message}")
  end

  def sync_account
    return if @account.suspended?

    records.each do |record|
      next if record.inbox_name.blank?

      client.set_chatwoot(record.external_id, chatwoot_payload(record.inbox_name))
    rescue Whatsapp::EvolutionClient::Error => e
      Rails.logger.warn("Evolution account sync failed for #{record.external_id}: #{e.message}")
    end
  end

  def suspend_account
    records.each do |record|
      next if record.external_id.blank?

      client.set_chatwoot(record.external_id, chatwoot_payload(record.inbox_name, enabled: false))
      record.update!(metadata: record.metadata.to_h.merge('suspended_at' => Time.current.iso8601))
    rescue Whatsapp::EvolutionClient::Error => e
      Rails.logger.warn("Evolution suspend failed for #{record.external_id}: #{e.message}")
    end
  end

  def resume_account
    records.each do |record|
      next if record.external_id.blank?

      client.set_chatwoot(record.external_id, chatwoot_payload(record.inbox_name, enabled: true))
      record.update!(metadata: record.metadata.to_h.except('suspended_at'))
    rescue Whatsapp::EvolutionClient::Error => e
      Rails.logger.warn("Evolution resume failed for #{record.external_id}: #{e.message}")
    end
  end

  def serialize(record)
    record.as_json(only: %i[id account_id inbox_id inbox_name external_id phone_number status created_at updated_at])
          .merge(
            'backend' => 'whatsapp',
            'recent_events' => record.whatsapp_connection_events.order(created_at: :desc).limit(10).map(&:push_event_data)
          )
  end

  def self.destroy_account(account_id)
    client = Whatsapp::EvolutionClient.new
    WhatsappConnection.where(account_id: account_id).find_each do |record|
      client.delete_instance(record.external_id)
      record.destroy!
    rescue Whatsapp::EvolutionClient::Error => e
      Rails.logger.warn("Evolution account cleanup failed for #{record.external_id}: #{e.message}")
    end
  end

  def self.destroy_inbox(inbox_id)
    record = WhatsappConnection.find_by(inbox_id: inbox_id)
    return false unless record

    client = Whatsapp::EvolutionClient.new
    client.delete_instance(record.external_id)
    record.destroy!
    true
  rescue Whatsapp::EvolutionClient::Error => e
    Rails.logger.warn("Evolution inbox cleanup failed for inbox #{inbox_id}: #{e.message}")
    false
  end

  private

  def sync_inbox_webhook(record)
    inbox = @account.inboxes.find_by(id: record.inbox_id)
    return unless inbox&.api?

    expected = Whatsapp::InboxProvisioner.webhook_url_for(record.external_id)
    inbox.channel.update!(webhook_url: expected) if inbox.channel.webhook_url != expected
  end

  def records
    WhatsappConnection.where(account_id: @account.id).order(:id)
  end

  def find(connection_id)
    WhatsappConnection.where(account_id: @account.id).find(connection_id)
  end

  def ensure_instance(record)
    return if client.instance_info(record.external_id).present?

    inbox = @account.inboxes.find_by(id: record.inbox_id)
    raise 'Inbox not found for WhatsApp connection' unless inbox

    client.create_instance(instance_payload(record.external_id, inbox))
  end

  def client
    @client ||= Whatsapp::EvolutionClient.new
  end

  def instance_payload(instance_name, inbox)
    config = chatwoot_payload(inbox.name)
    {
      instanceName: instance_name,
      qrcode: true,
      integration: 'WHATSAPP-BAILEYS',
      chatwootAccountId: config[:accountId],
      chatwootToken: config[:token],
      chatwootUrl: config[:url],
      chatwootNameInbox: config[:nameInbox],
      chatwootAutoCreate: true,
      chatwootSignMsg: false,
      chatwootReopenConversation: true,
      chatwootConversationPending: false,
      chatwootImportContacts: false,
      chatwootImportMessages: false,
      chatwootMergeBrazilContacts: false,
      chatwootOrganization: 'Chatwoot',
      chatwootLogo: ''
    }
  end

  def chatwoot_payload(inbox_name, enabled: true)
    {
      enabled: enabled,
      accountId: @account.id.to_s,
      token: Whatsapp::ServiceUser.token(@account),
      url: whatsapp_internal_chatwoot_url,
      nameInbox: inbox_name,
      autoCreate: true,
      signMsg: false,
      reopenConversation: true,
      conversationPending: false,
      importContacts: false,
      importMessages: false,
      mergeBrazilContacts: false,
      organization: 'Chatwoot',
      logo: ''
    }
  end

  def whatsapp_internal_chatwoot_url
    ENV.fetch('WHATSAPP_CHATWOOT_INTERNAL_URL', 'http://chatwoot:3000').chomp('/')
  end
end
