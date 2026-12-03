require 'net/http'
require 'uri'
require 'json'

# Sends replies and status changes to Chatwoot on behalf of the account's AgentBot,
# using the tenant-route tokens that the old n8n "Chatwoot API - Multi-account" workflow used.
module Ai
  class ChatwootClient
    def initialize(base_url:, bot_token:, agent_token:)
      @base_url = base_url.to_s.sub(%r{/+\z}, '')
      @bot_token = bot_token
      @agent_token = agent_token
    end

    def send_message(account_id, conversation_id, content, private: false, in_reply_to: nil)
      body = { content: content, message_type: 'outgoing', private: private }
      body[:content_attributes] = { in_reply_to: in_reply_to } if in_reply_to.present?

      post("/api/v1/accounts/#{account_id}/conversations/#{conversation_id}/messages", @bot_token, body)
    end

    def toggle_status(account_id, conversation_id, status)
      post("/api/v1/accounts/#{account_id}/conversations/#{conversation_id}/toggle_status", @bot_token,
           { status: status })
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
      uri = URI.parse("#{@base_url}#{path}")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = 3
      http.read_timeout = 30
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
end
