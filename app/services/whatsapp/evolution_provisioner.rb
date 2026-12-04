class Whatsapp::EvolutionProvisioner
  def initialize(account)
    @account = account
  end

  def connections
    records.map { |record| serialize(record) }
  end

  def create(label:, phone_number: nil)
    instance_name = Whatsapp::InstanceName.build(@account.id, label)
    assert_phone_available(phone_number)
    inbox = nil
    record = nil
    instance_created = false

    begin
      inbox = provision_inbox(label, instance_name)
      _, qr = create_evolution_instance(instance_name, inbox) { instance_created = true }
      info = client.instance_info(instance_name)
      assert_phone_available(info[:phone_number].presence || phone_number, except_external_id: instance_name)
      record = persist_connection(inbox, instance_name, info, phone_number)
      [inbox, record, qr]
    rescue StandardError
      cleanup_failed_create(instance_name, instance_created, inbox, record)
      raise
    end
  end

  def connection_data(connection_id)
    record = find(connection_id)
    sync_inbox_webhook(record)
    qr = client.connect_instance(record.external_id)
    info = client.instance_info(record.external_id)
    status = info[:status] || record.status
    detected_phone = info[:phone_number].presence
    updates = connection_updates(record, status, detected_phone)
    record.update!(updates) if updates.any?
    { 'connection' => serialize(record), 'qr' => qr, 'status' => status }
  rescue Whatsapp::NumberRegistry::DuplicateNumberError
    rollback_duplicate_connection(record)
    raise
  end

  def reconnect(connection_id)
    record = find(connection_id)
    ensure_instance(record)
    connection_data(connection_id)
  end

  def reconnect_inbox(inbox)
    record = WhatsappConnection.find_by(account_id: @account.id, inbox_id: inbox.id)
    return reconnect(record.id) if record

    assert_phone_available(inbox_phone(inbox))
    instance_name = Whatsapp::InstanceName.build(@account.id, inbox.name)
    instance_created = false

    begin
      _, qr = create_evolution_instance(instance_name, inbox) { instance_created = true }
      info = client.instance_info(instance_name)
      assert_phone_available(info[:phone_number].presence, except_external_id: instance_name)
      record = persist_connection(inbox, instance_name, info)
      { 'connection' => serialize(record), 'qr' => qr, 'status' => record.status }
    rescue StandardError
      cleanup_failed_create(instance_name, instance_created, nil, nil)
      raise
    end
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

  def provision_inbox(label, instance_name)
    Whatsapp::InboxProvisioner.new(
      account: @account,
      label: label,
      instance_name: instance_name
    ).perform
  end

  def create_evolution_instance(instance_name, inbox)
    created = client.create_instance(instance_payload(instance_name, inbox))
    yield if block_given?
    qr = client.extract_qr(created) || client.connect_instance(instance_name)
    [created, qr]
  end

  def persist_connection(inbox, instance_name, info, fallback_phone = nil)
    WhatsappConnection.create!(
      account_id: @account.id,
      inbox_id: inbox.id,
      inbox_name: inbox.name,
      inbox_identifier: inbox.channel.identifier,
      external_id: instance_name,
      phone_number: info[:phone_number].presence || fallback_phone.presence,
      status: info[:status] || 'connecting',
      metadata: {}
    )
  end

  def assert_phone_available(phone_number, except_external_id: nil, except_id: nil)
    return if phone_number.blank?

    number_registry.assert_available!(phone_number, except_id: except_id, except_external_id: except_external_id)
  end

  def inbox_phone(inbox)
    inbox.channel.additional_attributes.to_h['phone_number']
  end

  def cleanup_failed_create(instance_name, instance_created, inbox, record)
    delete_instance_safely(instance_name) if instance_created
    inbox&.destroy!
    record&.destroy!
  rescue StandardError => e
    Rails.logger.warn("Evolution create cleanup failed for #{instance_name}: #{e.message}")
  end

  def delete_instance_safely(instance_name)
    client.delete_instance(instance_name)
  rescue StandardError => e
    Rails.logger.warn("Evolution instance cleanup failed for #{instance_name}: #{e.message}")
  end

  def connection_updates(record, status, detected_phone)
    updates = {}
    apply_detected_phone!(updates, record, detected_phone)
    updates[:status] = status if status.present? && status != record.status
    updates
  end

  def apply_detected_phone!(updates, record, detected_phone)
    return unless detected_phone.present? && detected_phone != record.phone_number

    assert_phone_available(detected_phone, except_id: record.id, except_external_id: record.external_id)
    updates[:phone_number] = detected_phone
  end

  def rollback_duplicate_connection(record)
    delete_instance_safely(record.external_id)
    record.destroy!
  rescue StandardError => e
    Rails.logger.warn("Evolution duplicate rollback failed for #{record.external_id}: #{e.message}")
  end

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

  def number_registry
    @number_registry ||= Whatsapp::NumberRegistry.new(client: client)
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
