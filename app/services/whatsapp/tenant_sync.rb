# Coordinates Chatwoot account/inbox lifecycle with the Evolution API.
# Evolution is the only WhatsApp backend; each number is one Evolution instance.
class Whatsapp::TenantSync
  def initialize(account)
    @account = account
  end

  def provision
    true
  end

  def update
    provisioner.sync_account
  end

  def self.cleanup(account_id)
    Whatsapp::EvolutionProvisioner.destroy_account(account_id)
  end

  def cleanup(account_id)
    self.class.cleanup(account_id)
  end

  def connections
    provisioner.connections
  end

  def create_connection(label:, phone_number: nil)
    inbox, record, qr = provisioner.create(label: label, phone_number: phone_number)
    [inbox, { 'connection' => provisioner.serialize(record), 'qr' => qr, 'warnings' => [] }]
  end

  def connection(connection_id)
    provisioner.connection_data(connection_id)
  end

  def reconnect(connection_id)
    provisioner.reconnect(connection_id)
  end

  def reconnect_inbox(inbox)
    provisioner.reconnect_inbox(inbox)
  end

  def disconnect_connection(connection_id)
    provisioner.disconnect(connection_id)
  end

  def destroy_connection(connection_id)
    provisioner.destroy(connection_id)
  end

  def sync_inbox(inbox)
    provisioner.sync_inbox(inbox)
  end

  def cleanup_inbox(inbox_id)
    provisioner.destroy_for_inbox(inbox_id)
  end

  def self.cleanup_inbox(inbox_id)
    Whatsapp::EvolutionProvisioner.destroy_inbox(inbox_id)
  end

  private

  def provisioner
    @provisioner ||= Whatsapp::EvolutionProvisioner.new(@account)
  end
end
