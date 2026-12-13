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

    ROUTING_SUFFIXES = %w[floor nitro].freeze

    # routing (OpenRouter only): 'floor'/'nitro' append the model variant suffix, 'flex' sends
    # service_tier: flex on chat requests. nil/'default' leaves requests untouched.
    def initialize(api_key: nil, base_url: nil, debug: false, account_id: nil, routing: nil, role: nil)
      @routing = routing.to_s
      @api_key = api_key.presence || ENV.fetch('OPENROUTER_API_KEY')
      @base_url = (base_url.presence || ENV.fetch('OPENROUTER_BASE_URL', DEFAULT_BASE_URL)).to_s.sub(%r{/+\z}, '')
      @debug = debug
      @account_id = account_id
      @role = role
    end

    def chat(body)
      post('/chat/completions', body)
    end

    def embeddings(model, input)
      post('/embeddings', { model: model, input: input })
    end

    # OpenRouter Responses API, used for video/audio input content.
    def responses(body)
      post('/responses', body)
    end

    # => [{ index:, score: }] best first; index points into `documents`.
    def rerank(model, query, documents, top_n: nil)
      body = { model: model, query: query, documents: documents }
      body[:top_n] = top_n if top_n
      Array(post('/rerank', body)['results']).map { |r| { index: r['index'].to_i, score: r['relevance_score'].to_f } }
    end

    private

    def post(path, body)
      body = apply_routing(path, body)
      uri = URI.parse("#{@base_url}#{path}")
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = 10
      http.read_timeout = 90
      request = Net::HTTP::Post.new(uri.request_uri, headers)
      request.body = body.to_json
      response = http.request(request)
      raise Error, "OpenRouter HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      data = JSON.parse(response.body)
      log_usage(path, body, data) if @debug
      record_usage(path, body, data)
      data
    end

    def apply_routing(path, body)
      return body if @routing.blank? || @routing == 'default' || path.include?('rerank')

      if ROUTING_SUFFIXES.include?(@routing)
        body = body.merge(model: with_variant(body[:model])) if body[:model].present?
        body = body.merge(models: Array(body[:models]).map { |m| with_variant(m) }) if body[:models].present?
      elsif @routing == 'flex' && path.include?('chat')
        body = body.merge(service_tier: 'flex')
      end
      body
    end

    def with_variant(model)
      model = model.to_s
      model.include?(':') ? model : "#{model}:#{@routing}"
    end

    # Persists usage for the superadmin cost report; must never break the AI call itself.
    def record_usage(path, body, data)
      usage = data['usage'] || {}
      tracker = Ai::LlmCallTracker.current
      tracker&.add(usage['cost'])
      N8nAiLlmUsage.create!(
        account_id: @account_id, role: @role, source: tracker&.source, kind: usage_kind(path),
        model: (data['model'].presence || body[:model] || body['model']).to_s.presence,
        input_tokens: (usage['prompt_tokens'] || usage['total_tokens']).to_i, output_tokens: usage['completion_tokens'].to_i,
        cached_tokens: usage.dig('prompt_tokens_details', 'cached_tokens').to_i,
        reasoning_tokens: usage.dig('completion_tokens_details', 'reasoning_tokens').to_i,
        cost_usd: usage['cost'], created_at: Time.current
      )
    rescue StandardError => e
      Rails.logger.warn("[Ai::LLM] usage not recorded: #{e.message}")
    end

    def usage_kind(path)
      return 'rerank' if path.include?('rerank')

      path.include?('embedding') ? 'embeddings' : 'chat'
    end

    # Extracts text from a Responses API result. Providers use either output_text
    # or an output array containing content parts.
    def self.response_text(data)
      direct = data.to_h['output_text'].to_s.strip
      return direct if direct.present?

      Array(data.to_h['output']).flat_map do |item|
        Array(item.to_h['content']).filter_map do |part|
          part.to_h['text'] if %w[output_text text].include?(part.to_h['type'].to_s)
        end
      end.join("\n").strip
    end

    # Logs model + token/cost usage when the account's is_debug setting is enabled.
    def log_usage(path, body, data)
      usage = data['usage'] || {}
      requested = body[:model] || body['model'] || Array(body[:models] || body['models']).join(',')
      used = data['model'].presence || requested
      kind = usage_kind(path)
      parts = ['[Ai::LLM]', "account=#{@account_id}", "kind=#{kind}", "requested=#{requested}", "used=#{used}"]
      parts << "in=#{usage['prompt_tokens']}" if usage.key?('prompt_tokens')
      parts << "out=#{usage['completion_tokens']}" if usage.key?('completion_tokens')
      cached = usage.dig('prompt_tokens_details', 'cached_tokens')
      parts << "cached=#{cached}" unless cached.nil?
      reasoning = usage.dig('completion_tokens_details', 'reasoning_tokens')
      parts << "reasoning=#{reasoning}" unless reasoning.nil?
      cost = usage['cost']
      parts << "cost=$#{Kernel.format('%.8f', cost.to_f)}" unless cost.nil?
      Rails.logger.info(parts.join(' '))
    end

    def headers
      {
        'Content-Type' => 'application/json',
        'Authorization' => "Bearer #{@api_key}"
      }
    end
  end
end
