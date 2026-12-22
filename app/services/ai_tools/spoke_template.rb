require 'shellwords'

# Parses and builds the curl-style api_template used by the Hub Router. The UI
# works with structured fields (method/url/headers/body) while storage stays
# backward-compatible with existing api_template values.
module AiTools
  class SpokeTemplate
    def self.parse(template)
      tokens = Shellwords.split(template.to_s)
      method = ''
      url = ''
      body = nil
      headers = {}
      i = 1
      while i < tokens.length
        token = tokens[i]
        case token
        when '-X', '--request'
          method = tokens[i + 1].to_s
          i += 1
        when '-H', '--header'
          header = tokens[i + 1].to_s
          name, value = header.split(':', 2)
          headers[name.strip] = value.to_s.strip if name.present?
          i += 1
        when '-d', '--data', '--data-raw', '--data-binary'
          body = tokens[i + 1].to_s
          i += 1
        else
          url = token unless token.start_with?('-')
        end
        i += 1
      end
      method = body ? 'POST' : 'GET' if method.blank?
      { method: method.upcase, url: url, headers: headers, body: body }
    end

    def self.build(method:, url:, headers: {}, body: nil)
      verb = method.to_s.upcase.presence || (body.present? ? 'POST' : 'GET')
      parts = ['curl', '-X', verb, quote(url)]
      headers.to_h.each do |name, value|
        next if name.blank? || value.blank?

        parts << '-H' << quote("#{name}: #{value}")
      end
      parts << '-d' << quote(body) if body.present?
      parts.join(' ')
    end

    def self.quote(value)
      # Keep shell escaping, but leave {parameter} braces unescaped so the
      # router's placeholder scanner can see them in api_template.
      Shellwords.escape(value.to_s).gsub(/\\([{}])/, '\1')
    end
  end
end
