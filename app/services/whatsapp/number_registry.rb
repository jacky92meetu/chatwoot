class Whatsapp::NumberRegistry
  class DuplicateNumberError < StandardError; end

  attr_reader :client

  def initialize(client: Whatsapp::EvolutionClient.new)
    @client = client
  end

  def self.normalize(value)
    value.to_s.split('@').first.to_s.split(':').first.to_s.gsub(/\D/, '')
  end

  def assert_available!(phone_number, except_id: nil, except_external_id: nil)
    phone = self.class.normalize(phone_number)
    return if phone.blank?

    connection = duplicate_connection(phone, except_id: except_id)
    if connection
      raise DuplicateNumberError,
            "This WhatsApp number is already connected to Chatwoot inbox ##{connection.inbox_id}."
    end

    instance = duplicate_instance(phone, except_external_id: except_external_id)
    return unless instance

    raise DuplicateNumberError,
          "This WhatsApp number already exists in Evolution as '#{instance[:name]}' but is not linked to this Chatwoot inbox. " \
          'Clear the orphan instance from Super Admin → AI Management first.'
  end

  def duplicate_connection(phone, except_id: nil)
    normalized = self.class.normalize(phone)
    WhatsappConnection.where.not(id: except_id).find_each do |connection|
      next unless active_inbox?(connection)

      return connection if self.class.normalize(connection.phone_number) == normalized
    end
    nil
  end

  def duplicate_instance(phone, except_external_id: nil)
    normalized = self.class.normalize(phone)
    client.fetch_instances.each do |entry|
      instance = entry['instance'] || entry
      name = instance_name(instance)
      next if name.blank? || name.to_s == except_external_id.to_s

      instance_phone = self.class.normalize(instance_phone_value(instance))
      next unless instance_phone == normalized

      return { name: name, phone_number: instance_phone }
    end
    nil
  rescue StandardError
    nil
  end

  private

  def instance_name(instance)
    instance['instanceName'].presence || instance['name']
  end

  def active_inbox?(connection)
    connection.inbox_id.present? && Inbox.exists?(id: connection.inbox_id)
  end

  def instance_phone_value(instance)
    instance['number'] || instance['ownerJid'] || instance['owner'] ||
      instance['phoneNumber'] || instance['phone_number']
  end
end
