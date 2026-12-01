require 'net/http'
require 'uri'
require 'json'

# Minimal OpenRouter HTTP client used by the AI hub (chat completions + embeddings).
# The API key can be supplied per account (hub config setting) or fall back to the
# server-wide OPENROUTER_API_KEY.
module Ai
  class OpenRouter
    class Error < StandardError; end

    DEFAULT_BASE_URL = 'https://openrouter.ai/api/v1'

    def initialize(api_key: nil, base_url: nil)
      @api_key = api_key.presence || ENV.fetch('OPENROUTER_API_KEY')
      @base_url = (base_url.presence || ENV.fetch('OPENROUTER_BASE_URL', DEFAULT_BASE_URL)).to_s.sub(%r{/+\z}, '')
    end

    def chat(body)
      post('/chat/completions', body)
    end

    def embeddings(model, input)
      post('/embeddings', { model: model, input: input })
    end

    private

    def post(path, body)
      uri = URI.parse("#{@base_url}#{path}")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = 10
      http.read_timeout = 90
      request = Net::HTTP::Post.new(uri.request_uri, headers)
      request.body = body.to_json
      response = http.request(request)
      raise Error, "OpenRouter HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      JSON.parse(response.body)
    end

    def headers
      {
        'Content-Type' => 'application/json',
        'Authorization' => "Bearer #{@api_key}"
      }
    end
  end
end
