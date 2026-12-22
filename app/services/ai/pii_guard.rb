require 'net/http'
require 'uri'
require 'json'

# Scrubs PII from the customer's message before it is sent to external LLMs.
# Mirrors the old ai_tools "PII Guard" HTTP call; fails closed when redaction is unavailable.
module Ai
  class PiiGuard
    class Error < StandardError; end

    URL = ENV.fetch('PII_GUARD_URL', 'http://pii-guard:8000/redact')

    def redact(text)
      uri = URI.parse(URL)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = 3
      http.read_timeout = 15
      request = Net::HTTP::Post.new(uri.request_uri, 'Content-Type' => 'application/json')
      request.body = { text: text }.to_json
      response = http.request(request)
      raise Error, "PII Guard HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      JSON.parse(response.body)
    end
  end
end
