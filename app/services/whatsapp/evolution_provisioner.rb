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
    status = client.instance_status(instance_name) || 'connecting'

    record = WhatsappConnection.create!(
      account_id: @account.id,
      inbox_id: inbox.id,
      inbox_name: inbox.name,
      inbox_identifier: inbox.channel.identifier,
      external_id: instance_name,
      phone_number: phone_number.presence,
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
    qr = client.connect_instance(record.external_id)
    status = client.instance_status(record.external_id)
    record.update!(status: status) if status.present? && status != record.status
    { 'connection' => serialize(record), 'qr' => qr, 'status' => status }
  end

  def reconnect(connection_id)
    connection_data(connection_id)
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
    record = WhatsappConnection.find_by(inbox_id: inbox.id)
    return unless record

    record.update!(inbox_name: inbox.name, inbox_identifier: inbox.channel.identifier)
    client.set_chatwoot(record.external_id, chatwoot_payload(inbox.name))
  rescue Whatsapp::EvolutionClient::Error => e
    Rails.logger.warn("Evolution inbox sync failed for inbox #{inbox.id}: #{e.message}")
  end

  def sync_account
    records.each do |record|
      next if record.inbox_name.blank?

      client.set_chatwoot(record.external_id, chatwoot_payload(record.inbox_name))
    rescue Whatsapp::EvolutionClient::Error => e
      Rails.logger.warn("Evolution account sync failed for #{record.external_id}: #{e.message}")
    end
  end

  def serialize(record)
    record.as_json(only: %i[id account_id inbox_id inbox_name external_id phone_number status created_at updated_at])
          .merge('backend' => 'evolution')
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

  def records
    WhatsappConnection.where(account_id: @account.id).order(:id)
  end

  def find(connection_id)
    WhatsappConnection.where(account_id: @account.id).find(connection_id)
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

  def chatwoot_payload(inbox_name)
    {
      enabled: true,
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
