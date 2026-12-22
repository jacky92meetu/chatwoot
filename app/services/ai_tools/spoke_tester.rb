# Runs a spoke's API call once with temporary inputs (no LLM involved) so it can be verified before the AI uses it.
module AiTools
  class SpokeTester
    OPEN_TIMEOUT = 3
    READ_TIMEOUT = 10
    PREVIEW_CHARS = 2000
    TOKEN_TTL = 15.minutes
    SENSITIVE_HEADER = /authorization|token|key|secret|cookie/i

    def self.verifier
      Rails.application.message_verifier('spoke_verification')
    end

    def self.issue_token(account_id, digest)
      verifier.generate({ 'a' => account_id, 'd' => digest }, expires_in: TOKEN_TTL)
    end

    def self.token_valid?(token, account_id, digest)
      payload = verifier.verified(token.to_s)
      payload.is_a?(Hash) && payload['a'] == account_id && payload['d'] == digest
    end

    def self.global_vars(account_id)
      AiToolsHubGlobalVar.where(account_id: account_id, is_active: true).to_h { |v| [v.name, v.value] }
                     .except('openrouterApiKey', 'openrouterBaseUrl')
    end

    # Placeholders the tester has to ask for: not a Global Var and not a stored parameter default.
    def self.input_fields(api_template, parameters, account_id, auth_vars: {})
      filled = (parameters || {}).reject { |_, v| v.to_s.strip.empty? }
      known = global_vars(account_id).keys + filled.keys + (auth_vars || {}).keys + Ai::CustomerPhone::PLACEHOLDERS
      AiTools::SpokeRequest.placeholders(api_template) - known
    end

    def initialize(account_id:, api_template:, parameters: {}, inputs: {}, auth_vars: {})
      @account_id = account_id
      @auth_vars = auth_vars.is_a?(Hash) ? auth_vars : {}
      @api_template = api_template.to_s
      @parameters = parameters.is_a?(Hash) ? parameters.reject { |_, v| Ai::CustomerPhone.reference?(v) } : {}
      @inputs = inputs.is_a?(Hash) ? inputs.transform_keys(&:to_s) : {}
    end

    def call
      globals = self.class.global_vars(@account_id).merge(@auth_vars)
      vars = globals.merge(sample_customer_vars).merge(@parameters).merge(@inputs.reject { |_, v| v.to_s.strip.empty? }).merge(@auth_vars)
      missing = AiTools::SpokeRequest.placeholders(@api_template) - vars.keys
      return failure("Missing test input: #{missing.join(', ')}", missing: missing) if missing.any?

      request = AiTools::SpokeRequest.build(@api_template, vars)
      return failure('Request has no URL') if request[:url].blank?
      return failure(url_error(request[:url])) if url_error(request[:url])

      limits = Ai::SpokeLimits.for(@account_id)
      result = AiTools::SpokeRequest.perform(request, max_bytes: limits['maxResponseKb'] * 1024,
                                                  open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT)
      report(request, result, limits, globals)
    end

    private

    # Verification has no real customer, so the reserved phone placeholders get a sample number.
    def sample_customer_vars
      Ai::CustomerPhone::PLACEHOLDERS.index_with { Ai::CustomerPhone::SAMPLE }
    end

    def url_error(url)
      @url_error ||= AiTools::SpokeUrlGuard.allowed?(url, account_id: @account_id) ? nil : 'URL is not allowed (private or blocked address)'
    end

    def report(request, result, limits, globals)
      base = { status: result.status, ms: result.ms, bytes: result.bytes, method: request[:method],
               url: mask(request[:url], globals),
               estimated_tokens: Ai::SpokeLimits.estimate_tokens(result.raw), max_llm_input_tokens: limits['maxLlmInputTokens'] }
      return base.merge(ok: false, error: result.error) if result.error
      return base.merge(ok: false, error: "Response is larger than the #{limits['maxResponseKb']} KB limit") if result.too_large
      return base.merge(ok: false, error: "HTTP #{result.status}", preview: preview(result, globals)) unless result.status.between?(200, 299)
      return base.merge(ok: false, error: 'Response is not valid JSON', preview: preview(result, globals)) if result.data.nil?

      base.merge(ok: true, preview: preview(result, globals))
    end

    def preview(result, globals)
      mask(result.raw.to_s.first(PREVIEW_CHARS), globals)
    end

    def mask(text, globals)
      globals.values.map(&:to_s).reject { |v| v.length < 6 }.reduce(text.to_s) { |acc, v| acc.gsub(v, '***') }
    end

    def failure(message, extra = {})
      { ok: false, error: message }.merge(extra)
    end
  end
end
