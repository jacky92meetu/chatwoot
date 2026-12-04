class Whatsapp::OrphanInstanceCleanup
  def initialize(client: nil)
    @client = client
  end

  def preview
    return [] unless Whatsapp::EvolutionClient.configured?

    linked = WhatsappConnection.pluck(:external_id)
    client.fetch_instances.filter_map { |entry| orphan_entry(entry, linked) }
  rescue StandardError => e
    Rails.logger.warn("[WhatsApp orphan cleanup] preview failed: #{e.class}: #{e.message}")
    []
  end

  def purge!
    preview.filter_map do |instance|
      client.delete_instance(instance[:name])
      Rails.logger.info("[WhatsApp orphan cleanup] removed instance=#{instance[:name]}")
      instance[:name]
    rescue StandardError => e
      Rails.logger.warn("[WhatsApp orphan cleanup] failed instance=#{instance[:name]}: #{e.message}")
      nil
    end
  end

  private

  def client
    @client ||= Whatsapp::EvolutionClient.new
  end

  def orphan_entry(entry, linked)
    instance = entry['instance'] || entry
    name = instance['instanceName'].presence || instance['name']
    return if name.blank?
    return if linked.include?(name) && valid_inbox_for?(name)

    {
      name: name,
      status: instance['connectionStatus'] || instance['status'],
      phone_number: extract_phone(instance)
    }
  end

  def valid_inbox_for?(external_id)
    connection = WhatsappConnection.find_by(external_id: external_id)
    connection&.inbox_id && Inbox.exists?(id: connection.inbox_id)
  end

  def extract_phone(instance)
    value = instance['number'] || instance['ownerJid'] || instance['owner'] ||
            instance['phoneNumber'] || instance['phone_number']
    Whatsapp::NumberRegistry.normalize(value).presence
  end
end
