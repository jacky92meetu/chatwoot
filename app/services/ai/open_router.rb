require 'net/http'
require 'uri'
require 'json'
require 'time'

# Minimal OpenRouter HTTP client used by the AI hub (chat completions + embeddings).
# The API key can be supplied per account (hub config setting) or fall back to the
# server-wide OPENROUTER_API_KEY.
module Ai
  class OpenRouter
    class Error < StandardError
      attr_reader :status, :body, :retry_after, :path, :account_id, :role

      def initialize(message = nil, status: nil, body: nil, retry_after: nil, path: nil, account_id: nil, role: nil)
        super(message)
        @status = status
        @body = body
        @retry_after = retry_after
        @path = path
        @account_id = account_id
        @role = role
      end

      def retryable?
        false
      end
    end

    class RateLimitError < Error
      def retryable?
        true
      end
    end

    class TransientError < Error
      def retryable?
        true
      end
    end

    DEFAULT_BASE_URL = 'https://openrouter.ai/api/v1'
    MAX_ATTEMPTS = 3
    MAX_INLINE_WAIT = 8.0
    RETRYABLE_NETWORK_ERRORS = [Net::OpenTimeout, Net::ReadTimeout, Errno::ECONNRESET, Errno::ETIMEDOUT,
                                Errno::ECONNREFUSED, Errno::EHOSTUNREACH, SocketError].freeze

    # routing (OpenRouter only): 'floor'/'nitro' append the model variant suffix (provider sort for embeddings),
    # 'flex' sends service_tier: flex on chat and responses requests. nil/'default' leaves requests untouched.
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

    def embeddings(model, input, dimensions: nil)
      body = { model: model, input: input }
      body[:dimensions] = dimensions if dimensions.present?
      post('/embeddings', body)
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
      attempts = 0

      loop do
        attempts += 1
        wait = nil
        begin
          token = acquire_rate_limit(body)
          begin
            response = perform_request(uri, path, body)
          ensure
            Ai::RateLimiter.release(token)
          end
          return handle_success(path, body, response)
        rescue Ai::RateLimiter::Exceeded => e
          error = RateLimitError.new(e.message, status: 429, retry_after: e.retry_after, path: path,
                                                      account_id: @account_id, role: @role)
          wait = retry_or_raise(error, path, body, attempts)
        rescue Error => e
          wait = retry_or_raise(e, path, body, attempts)
        rescue *RETRYABLE_NETWORK_ERRORS => e
          error = TransientError.new("OpenRouter network error: #{e.class}: #{e.message}", path: path,
                                                                                        account_id: @account_id, role: @role)
          wait = retry_or_raise(error, path, body, attempts)
        rescue StandardError => e
          log_failure(path, body, e)
          raise
        end
        sleep(wait) if wait.to_f.positive?
      end
    end

    def perform_request(uri, path, body)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = 10
      http.read_timeout = 90
      request = Net::HTTP::Post.new(uri.request_uri, headers)
      request.body = body.to_json
      response = http.request(request)
      return response if response.is_a?(Net::HTTPSuccess)

      raise build_http_error(response, path)
    end

    def handle_success(path, body, response)
      data = JSON.parse(response.body)
      log_usage(path, body, data) if @debug
      record_usage(path, body, data)
      data
    rescue JSON::ParserError => e
      raise TransientError.new("OpenRouter returned invalid JSON: #{e.message}", status: response.code.to_i,
                                                                               path: path, account_id: @account_id, role: @role)
    end

    def build_http_error(response, path)
      status = response.code.to_i
      body_text = response.body.to_s
      detail = error_detail(body_text)
      retry_after = parse_retry_after(response)
      klass = if status == 429 || status == 408
                RateLimitError
              elsif status >= 500
                TransientError
              else
                Error
              end
      klass.new("OpenRouter HTTP #{status}#{detail.present? ? ": #{detail}" : ''}", status: status,
                                                                                       body: body_text.first(2000),
                                                                                       retry_after: retry_after,
                                                                                       path: path,
                                                                                       account_id: @account_id,
                                                                                       role: @role)
    end

    def error_detail(body_text)
      data = JSON.parse(body_text)
      error = data['error']
      detail = error.is_a?(Hash) ? error['message'] : error
      detail.to_s.strip.first(500)
    rescue JSON::ParserError, TypeError
      body_text.to_s.strip.first(500)
    end

    def parse_retry_after(response)
      raw = response['Retry-After'].to_s.strip
      return nil if raw.empty?
      return raw.to_f if raw.match?(/\A\d+(\.\d+)?\z/)

      seconds = Time.httpdate(raw) - Time.current
      seconds.positive? ? seconds : nil
    rescue ArgumentError
      nil
    end

    def acquire_rate_limit(body)
      Ai::RateLimiter.acquire!(
        account_id: @account_id,
        provider: rate_limit_provider,
        model: rate_limit_model(body)
      )
    end

    def rate_limit_provider
      URI.parse(@base_url).host.presence || 'openrouter'
    rescue URI::InvalidURIError
      'openrouter'
    end

    def rate_limit_model(body)
      model = body[:model] || body['model'] || Array(body[:models] || body['models']).first
      model.to_s.presence || 'unknown'
    end

    # Returns the wait time when the error should be retried inline; raises when it
    # must bubble up (non-retryable, attempts exhausted, or long Retry-After).
    def retry_or_raise(error, path, body, attempts)
      should_retry = error.retryable? && attempts < MAX_ATTEMPTS && error.retry_after.to_f <= MAX_INLINE_WAIT
      wait = inline_wait(attempts, error.retry_after)
      log_failure(path, body, error, retrying_in: should_retry ? wait : nil)
      raise error unless should_retry

      wait
    end

    def inline_wait(attempts, retry_after)
      return 0.0 if Rails.env.test?
      return [retry_after.to_f, MAX_INLINE_WAIT].min if retry_after.to_f.positive?

      base = 0.5 * (2**(attempts - 1))
      [base + (rand * base * 0.5), MAX_INLINE_WAIT].min
    end

    def log_failure(path, body, error, retrying_in: nil)
      Rails.logger.warn(
        "[Ai::OpenRouter] account=#{@account_id} role=#{@role} path=#{path} model=#{rate_limit_model(body)} " \
        "status=#{error.try(:status)} retry_after=#{error.try(:retry_after)} retrying_in=#{retrying_in} " \
        "error=#{error.message} body=#{error.try(:body).to_s.first(300).inspect}"
      )
    end

    PROVIDER_SORTS = { 'floor' => 'price', 'nitro' => 'throughput' }.freeze

    def apply_routing(path, body)
      return body if @routing.blank? || @routing == 'default' || path.include?('rerank')

      if @routing == 'flex'
        path.include?('embeddings') ? body : body.merge(service_tier: 'flex')
      elsif path.include?('embeddings')
        # Embedding slugs don't take the :floor/:nitro variants, so use the provider sort they stand for.
        body.merge(provider: body[:provider].to_h.merge(sort: PROVIDER_SORTS.fetch(@routing)))
      else
        apply_variant(body)
      end
    end

    def apply_variant(body)
      body = body.merge(model: with_variant(body[:model])) if body[:model].present?
      body = body.merge(models: Array(body[:models]).map { |m| with_variant(m) }) if body[:models].present?
      body
    end

    def with_variant(model)
      model = model.to_s
      model.include?(':') ? model : "#{model}:#{@routing}"
    end

    # Persists usage for the superadmin cost report; must never break the AI call itself.
    def record_usage(path, body, data)
      usage = data['usage'] || {}
      tokens = token_counts(usage)
      tracker = Ai::LlmCallTracker.current
      tracker&.add(usage['cost'])
      AiToolsAiLlmUsage.create!(
        account_id: @account_id, role: @role, source: tracker&.source, kind: usage_kind(path),
        model: (data['model'].presence || body[:model] || body['model']).to_s.presence,
        input_tokens: (tokens[:in] || usage['total_tokens']).to_i, output_tokens: tokens[:out].to_i,
        cached_tokens: tokens[:cached].to_i, reasoning_tokens: tokens[:reasoning].to_i,
        cost_usd: usage['cost'], cycle_id: AiTools::BillingCycle.current_id(@account_id), created_at: Time.current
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
      parts = ['[Ai::LLM]', "account=#{@account_id}", "role=#{@role}", "kind=#{kind}", "requested=#{requested}", "used=#{used}"]
      parts.concat(token_counts(usage).compact.map { |name, count| "#{name}=#{count}" })
      cost = usage['cost']
      parts << "cost=$#{Kernel.format('%.8f', cost.to_f)}" unless cost.nil?
      Rails.logger.info(parts.join(' '))
    end

    # Chat completions and the Responses API name the same token counts differently.
    def token_counts(usage)
      {
        in: usage['prompt_tokens'] || usage['input_tokens'],
        out: usage['completion_tokens'] || usage['output_tokens'],
        cached: usage.dig('prompt_tokens_details', 'cached_tokens') || usage.dig('input_tokens_details', 'cached_tokens'),
        reasoning: usage.dig('completion_tokens_details', 'reasoning_tokens') || usage.dig('output_tokens_details', 'reasoning_tokens')
      }
    end

    def headers
      {
        'Content-Type' => 'application/json',
        'Authorization' => "Bearer #{@api_key}"
      }
    end
  end
end
