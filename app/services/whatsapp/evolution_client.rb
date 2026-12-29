require 'net/http'
require 'json'
require 'uri'

# Internal client for the Evolution API (WhatsApp backend).
# The Evolution API is only reachable on the internal Docker network.
class Whatsapp::EvolutionClient
  class Error < StandardError; end

  def self.configured?
    ENV['EVOLUTION_API_URL'].present? && ENV['EVOLUTION_API_KEY'].present?
  end

  def initialize(base_url: ENV.fetch('EVOLUTION_API_URL', nil), api_key: ENV.fetch('EVOLUTION_API_KEY', nil))
    @base_url = base_url.to_s.chomp('/')
    @api_key = api_key.to_s
    raise Error, 'Evolution API is not configured' if @base_url.blank? || @api_key.blank?
  end

  def create_instance(payload)
    request(Net::HTTP::Post, '/instance/create', payload)
  end

  def delete_instance(instance_name)
    request(Net::HTTP::Delete, "/instance/delete/#{ERB::Util.url_encode(instance_name)}")
  end

  def connect_instance(instance_name)
    extract_qr(request(Net::HTTP::Get, "/instance/connect/#{ERB::Util.url_encode(instance_name)}"))
  end

  def set_chatwoot(instance_name, payload)
    request(Net::HTTP::Post, "/chatwoot/set/#{ERB::Util.url_encode(instance_name)}", payload)
  end

  def fetch_instances
    response = request(Net::HTTP::Get, '/instance/fetchInstances')
    response.is_a?(Array) ? response : []
  end

  # Contacts stored by Evolution for this instance (direct customers and groups).
  def fetch_contacts(instance_name, page: 1, offset: 1000)
    path = "/chat/findContacts/#{ERB::Util.url_encode(instance_name)}"
    response = request(Net::HTTP::Post, path, { page: page, offset: offset })
    response.is_a?(Array) ? response : []
  rescue Error
    response = request(Net::HTTP::Post, path, {})
    response.is_a?(Array) ? response : []
  end

  def instance_status(instance_name)
    instance_info(instance_name)[:status]
  end

  def instance_phone_number(instance_name)
    instance_info(instance_name)[:phone_number]
  end

  def instance_info(instance_name)
    fetch_instances.each do |entry|
      instance = entry['instance'] || entry
      name = instance['instanceName'].presence || instance['name']
      next unless name.to_s == instance_name.to_s

      connection_status = instance['connectionStatus']
      status = if connection_status.is_a?(Hash)
                 connection_status['state']
               else
                 instance['status'].presence || connection_status
               end

      return {
        status: status,
        phone_number: extract_phone_number(instance)
      }
    end
    {}
  rescue Error
    {}
  end

  def extract_qr(payload)
    return nil unless payload.is_a?(Hash)

    candidate = payload['qrcode'].is_a?(Hash) ? payload['qrcode'] : payload
    qr = {
      'base64' => candidate['base64'],
      'code' => candidate['code'],
      'pairingCode' => candidate['pairingCode']
    }.compact
    qr.presence
  end

  def fetch_all_groups(instance_name, get_participants: false)
    path = "/group/fetchAllGroups/#{ERB::Util.url_encode(instance_name)}?getParticipants=#{get_participants}"
    request(Net::HTTP::Get, path)
  end

  def find_messages(instance_name, from:, to:, limit: 200)
    path = "/chat/findMessages/#{ERB::Util.url_encode(instance_name)}"
    body = { where: { messageTimestamp: { gte: from.utc.iso8601, lte: to.utc.iso8601 } }, offset: limit }
    response = request(Net::HTTP::Post, path, body)
    response.is_a?(Hash) ? Array(response.dig('messages', 'records')) : []
  end

  def send_presence(instance_name, number, presence:, delay: 0)
    path = "/chat/sendPresence/#{ERB::Util.url_encode(instance_name)}"
    request(Net::HTTP::Post, path, { number: number, presence: presence, delay: delay })
  end

  private

  def extract_phone_number(instance)
    value = instance['number'] || instance['ownerJid'] || instance['owner'] ||
            instance['phoneNumber'] || instance['phone_number']
    value.to_s.split('@').first.to_s.split(':').first.presence
  end

  def request(method, path, body = nil)
    uri = URI.join("#{@base_url}/", path.sub(%r{\A/}, ''))
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == 'https'
    http.open_timeout = 5
    http.read_timeout = 30

    req = method.new(uri)
    req['apikey'] = @api_key
    req['Content-Type'] = 'application/json'
    req['Accept'] = 'application/json'
    req.body = body.to_json if body

    response = http.request(req)
    parsed = response.body.present? ? JSON.parse(response.body) : {}
    return parsed if response.code.to_i < 400
    return nil if response.code.to_i == 404

    message = parsed.is_a?(Hash) ? (parsed['message'] || parsed['error']) : nil
    raise Error, message.presence || "Evolution API returned HTTP #{response.code}"
  rescue JSON::ParserError
    raise Error, "Evolution API returned an invalid response (HTTP #{response.code})"
  end
end
