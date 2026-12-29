require 'net/http'
require 'uri'
require 'json'

# Sends replies and status changes to Chatwoot on behalf of the account's AgentBot,
# using the tenant-route tokens that the old ai_tools "Chatwoot API - Multi-account" workflow used.
class Ai::ChatwootClient
  def initialize(base_url:, bot_token:, agent_token:)
    @base_url = base_url.to_s.sub(%r{/+\z}, '')
    @bot_token = bot_token
    @agent_token = agent_token
  end

  def send_message(account_id, conversation_id, content, private: false, in_reply_to: nil, source_message_id: nil) # rubocop:disable Metrics/ParameterLists
    body = { content: content, message_type: 'outgoing', private: private }
    attributes = { ai_generated: true }
    attributes[:in_reply_to] = in_reply_to if in_reply_to.present?
    attributes[:ai_source_message_id] = source_message_id if source_message_id.present?
    body[:content_attributes] = attributes

    post("/api/v1/accounts/#{account_id}/conversations/#{conversation_id}/messages", @bot_token, body)
  end

  def toggle_status(account_id, conversation_id, status)
    post("/api/v1/accounts/#{account_id}/conversations/#{conversation_id}/toggle_status", @bot_token,
         { status: status })
  end

  def toggle_typing_status(account_id, conversation_id, typing_status, is_private: false)
    post_with_timeout("/api/v1/accounts/#{account_id}/conversations/#{conversation_id}/toggle_typing_status", @bot_token,
                      { typing_status: typing_status, is_private: is_private },
                      open_timeout: 2, read_timeout: 3)
  end

  def set_custom_attributes(account_id, conversation_id, attributes)
    post("/api/v1/accounts/#{account_id}/conversations/#{conversation_id}/custom_attributes", @bot_token,
         { custom_attributes: attributes })
  end

  def inbox_members(account_id, inbox_id)
    get("/api/v1/accounts/#{account_id}/inbox_members/#{inbox_id}", @agent_token)
  end

  private

  def post(path, token, body)
    post_with_timeout(path, token, body)
  end

  def post_with_timeout(path, token, body, open_timeout: 3, read_timeout: 30)
    uri = URI.parse("#{@base_url}#{path}")
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == 'https'
    http.open_timeout = open_timeout
    http.read_timeout = read_timeout
    request = Net::HTTP::Post.new(uri.request_uri, headers(token))
    request.body = body.to_json
    http.request(request)
  end

  def get(path, token)
    uri = URI.parse("#{@base_url}#{path}")
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == 'https'
    http.open_timeout = 3
    http.read_timeout = 20
    http.request(Net::HTTP::Get.new(uri.request_uri, headers(token)))
  end

  def headers(token)
    { 'Content-Type' => 'application/json', 'api_access_token' => token }
  end
end
