require 'shellwords'
require 'net/http'

# Builds and performs the HTTP call of an API spoke from its curl-style api_template.
# Shared by live AI replies and the spoke Test/Verify feature so both behave identically.
module AiTools
  class SpokeRequest
    PLACEHOLDER = /\{([A-Za-z0-9_]+)\}/
    Result = Struct.new(:status, :data, :raw, :bytes, :ms, :error, :too_large, keyword_init: true) do
      def success?
        error.nil? && !too_large && status.to_i.between?(200, 299) && !data.nil?
      end
    end

    def self.placeholders(*texts)
      texts.flatten.compact.flat_map { |text| text.to_s.gsub(/\\([{}])/, '\1').scan(PLACEHOLDER).flatten }.uniq
    end

    def self.template_placeholders(template)
      placeholders(template)
    end

    # Substitutes {name} placeholders with vars and returns { method:, url:, headers:, body: }.
    def self.build(template, vars)
      tokens = Shellwords.shellsplit(template.to_s)
      request = { method: '', url: '', headers: {}, body: nil }
      i = 1
      while i < tokens.length
        token = tokens[i]
        if %w[-X --request].include?(token)
          request[:method] = tokens[i + 1]
          i += 1
        elsif %w[-H --header].include?(token)
          header = substitute(tokens[i + 1], vars, url: false)
          i += 1
          sep = header.index(':')
          request[:headers][header[0...sep].strip] = header[(sep + 1)..].to_s.strip if sep&.positive?
        elsif %w[-d --data --data-raw --data-binary].include?(token)
          request[:body] = substitute_body(tokens[i + 1], vars)
          i += 1
        elsif !token.start_with?('-')
          request[:url] = substitute(token, vars, url: true)
        end
        i += 1
      end
      finish(request)
    end

    def self.finish(request)
      request[:method] = request[:body] ? 'POST' : 'GET' if request[:method].to_s.empty?
      if request[:body] && request[:headers].none? { |k, _| k.casecmp('content-type').zero? }
        request[:headers]['Content-Type'] = 'application/json'
      end
      request
    end

    UNSET = '__spoke_unset__'.freeze

    # Fills a JSON body and drops members whose placeholder has no value, so optional fields the customer never gave
    # are omitted instead of being sent as a literal "{price}" (which is invalid JSON for numbers and booleans).
    def self.substitute_body(text, vars)
      filled = substitute(text, vars, url: false)
      return filled if placeholders(text).all? { |key| key == 'data' || vars[key].to_s.strip.present? }

      marked = text.gsub(PLACEHOLDER) do
        key = Regexp.last_match(1)
        vars[key].to_s.strip.present? || key == 'data' ? Regexp.last_match(0) : UNSET
      end
      parsed = JSON.parse(substitute(marked.gsub(/(?<!")#{UNSET}(?!")/, "\"#{UNSET}\""), vars, url: false))
      JSON.generate(drop_unset(parsed))
    rescue JSON::ParserError
      filled
    end

    def self.drop_unset(value)
      case value
      when Hash then value.reject { |_, v| v == UNSET }.transform_values { |v| drop_unset(v) }
      when Array then value.reject { |v| v == UNSET }.map { |v| drop_unset(v) }
      else value
      end
    end

    def self.substitute(text, vars, url:)
      text.gsub(PLACEHOLDER) do
        key = Regexp.last_match(1)
        next Regexp.last_match(0) unless vars.key?(key)

        value = vars[key]
        if key == 'data'
          value.is_a?(String) ? value : JSON.generate(value)
        else
          value = JSON.generate(value) if value.is_a?(Hash) || value.is_a?(Array)
          url && key != 'URL' ? URI.encode_www_form_component(value.to_s) : value.to_s
        end
      end
    end

    # Performs the request without following redirects, reading at most max_bytes of the response.
    def self.perform(request, max_bytes:, open_timeout: 3, read_timeout: 20)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      uri = URI.parse(request[:url])
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = open_timeout
      http.read_timeout = read_timeout
      request_class = {
        'GET' => Net::HTTP::Get,
        'POST' => Net::HTTP::Post,
        'PUT' => Net::HTTP::Put,
        'PATCH' => Net::HTTP::Patch,
        'DELETE' => Net::HTTP::Delete,
        'HEAD' => Net::HTTP::Head
      }.fetch(request[:method].to_s.upcase, Net::HTTP::Get)
      http_request = request_class.new(uri.request_uri, request[:headers])
      http_request.body = request[:body] if request[:body] && http_request.request_body_permitted?
      read(http, http_request, max_bytes, started)
    rescue StandardError => e
      Result.new(error: e.message.to_s.first(200), ms: elapsed_ms(started), bytes: 0)
    end

    def self.read(http, http_request, max_bytes, started)
      body = +''
      too_large = false
      status = nil
      http.request(http_request) do |response|
        status = response.code.to_i
        response.read_body do |chunk|
          body << chunk
          if body.bytesize > max_bytes
            too_large = true
            break
          end
        end
      end
      raw = body.byteslice(0, max_bytes).to_s.scrub
      Result.new(status: status, raw: raw, bytes: body.bytesize, ms: elapsed_ms(started), too_large: too_large,
                 data: too_large ? nil : parse_json(raw))
    end

    def self.parse_json(raw)
      JSON.parse(raw)
    rescue JSON::ParserError
      nil
    end

    def self.elapsed_ms(started)
      ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
    end
  end
end
