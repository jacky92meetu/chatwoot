require 'net/http'
require 'uri'
require 'json'
require 'yaml'
require 'set'

module AiTools
  class OpenapiImporter
    class Error < StandardError; end

    METHODS = %w[get post put patch delete].freeze

    def initialize(spoke_import)
      @import = spoke_import
      @account_id = spoke_import.account_id
    end

    def sync!
      spec = load_spec
      operations = parse_operations(spec)
      raise Error, 'No operations found in the OpenAPI/Swagger document.' if operations.empty?

      stats = { created: 0, updated: 0, deactivated: 0, total: operations.length }
      AiToolsSpokeImport.transaction do
        desired_names = []
        @used_names = Set.new
        AiTools::Limits.check!(@account_id, 'spokes', adding: new_operation_count(operations))
        operations.each do |operation|
          record = upsert_operation(operation)
          desired_names << record.name
          stats[record.previously_new_record? ? :created : :updated] += 1
        end
        stats[:deactivated] = @import.spokes.where.not(name: desired_names).update_all(is_active: false)
      end
      @import.update!(last_synced_at: Time.current, last_error: nil)
      stats
    rescue StandardError => e
      @import.update_columns(last_error: e.message.to_s[0, 2000], updated_at: Time.current)
      raise
    end

    # Fetches the document without saving anything so the form can pre-fill
    # its type, name and authentication settings.
    def preview
      spec = load_spec
      {
        title: spec.dig('info', 'title').to_s,
        spec_type: spec.key?('swagger') ? 'swagger' : 'openapi',
        operation_count: parse_operations(spec).length,
        auth: detect_auth(spec)
      }
    end

    private

    def detect_auth(spec)
      schemes = spec.dig('components', 'securitySchemes') || spec['securityDefinitions']
      return nil unless schemes.is_a?(Hash) && schemes.any?

      required = Array(spec['security']).flat_map { |item| item.is_a?(Hash) ? item.keys : [] }
      name = (required & schemes.keys).first || schemes.keys.first
      auth_from_scheme(schemes[name], name)
    end

    def auth_from_scheme(scheme, scheme_name)
      return nil unless scheme.is_a?(Hash)

      type = scheme['type'].to_s
      location = scheme['in'].to_s
      http_scheme = scheme['scheme'].to_s.downcase
      detected =
        if type == 'apiKey' && %w[header query].include?(location)
          { auth_type: location, auth_name: scheme['name'].to_s, auth_prefix: '' }
        elsif type == 'basic' || (type == 'http' && http_scheme == 'basic')
          { auth_type: 'header', auth_name: 'Authorization', auth_prefix: 'Basic' }
        elsif type == 'http' || %w[oauth2 openIdConnect].include?(type)
          { auth_type: 'header', auth_name: 'Authorization', auth_prefix: 'Bearer' }
        end
      detected&.merge(scheme_name: scheme_name.to_s)
    end

    def load_spec
      url = @import.url.to_s
      raise Error, 'Import URL must be a public http(s) URL.' unless AiTools::SpokeUrlGuard.allowed?(url, account_id: @account_id)

      body = fetch(url)
      parsed = begin
        JSON.parse(body)
      rescue JSON::ParserError
        YAML.safe_load(body, permitted_classes: [Date, Time], aliases: true)
      end
      raise Error, 'The import URL did not return a valid JSON or YAML OpenAPI/Swagger document.' unless parsed.is_a?(Hash)

      parsed
    end

    def fetch(url)
      current = url
      5.times do
        uri = URI.parse(current)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = 5
        http.read_timeout = 20
        response = http.request(Net::HTTP::Get.new(uri.request_uri, 'User-Agent' => 'Chatwoot-OpenAPI-Importer/1.0'))
        if [301, 302, 307, 308].include?(response.code.to_i) && response['location'].present?
          current = URI.join(current, response['location']).to_s
          next
        end
        raise Error, "Import URL returned HTTP #{response.code}." unless response.code.to_i == 200

        return response.body.to_s
      end
      raise Error, 'Too many redirects fetching the OpenAPI/Swagger document.'
    rescue URI::InvalidURIError
      raise Error, 'Import URL is not valid.'
    end

    def parse_operations(spec)
      base = base_url(spec)
      spec.fetch('paths', {}).flat_map do |path, path_item|
        next [] unless path_item.is_a?(Hash)

        METHODS.filter_map do |method|
          operation = path_item[method]
          next unless operation.is_a?(Hash)

          build_operation(spec, base, path, method, operation, path_item)
        end
      end
    end

    def base_url(spec)
      if spec['servers'].is_a?(Array) && spec['servers'].first.is_a?(Hash)
        server = spec['servers'].first
        url = server['url'].to_s
        variables = server['variables'].is_a?(Hash) ? server['variables'] : {}
        variables.each { |key, data| url = url.gsub("{#{key}}", data['default'].to_s) if data.is_a?(Hash) }
        return absolute_base(url)
      end

      if spec['host'].present?
        scheme = Array(spec['schemes']).first.presence || 'https'
        return "#{scheme}://#{spec['host']}#{spec['basePath']}".sub(%r{/+\z}, '')
      end

      uri = URI.parse(@import.url)
      "#{uri.scheme}://#{uri.host}#{uri.port && ![80, 443].include?(uri.port) ? ":#{uri.port}" : ''}"
    end

    def absolute_base(url)
      return url.sub(%r{/+\z}, '') if url.match?(%r{\Ahttps?://}i)

      uri = URI.parse(@import.url)
      URI.join("#{uri.scheme}://#{uri.host}", url).to_s.sub(%r{/+\z}, '')
    rescue URI::InvalidURIError
      url.sub(%r{/+\z}, '')
    end

    def build_operation(spec, base, path, method, operation, path_item)
      parameters = resolve_parameters(spec, Array(path_item['parameters']) + Array(operation['parameters']))
      auth = auth_needed?(spec, operation)
      query = []
      headers = {}
      parameters.each do |parameter|
        next unless parameter.is_a?(Hash)

        name = parameter['name'].to_s
        next if name.blank?
        next unless parameter['required'] == true

        case parameter['in']
        when 'query' then query << name
        when 'header' then headers[name] = "{#{name}}"
        end
      end

      query = apply_auth_query(query) if auth
      url = "#{base}#{path}"
      query.each_with_index do |name, index|
        url += "#{index.zero? && !url.include?('?') ? '?' : '&'}#{name}=#{query_parameter_value(name, auth)}"
      end

      body = nil
      body_fields = { required: [], optional: [] }
      schema = body_schema(spec, operation, parameters)
      if schema
        body, body_fields = body_template(spec, schema)
        headers['Content-Type'] = 'application/json'
      end
      headers = apply_auth_headers(headers) if auth
      body = apply_auth_body(body) if auth

      summary = operation['summary'].presence || operation['description'].presence || "#{method.upcase} #{path}"
      parameter_hints = parameters.filter_map do |parameter|
        next unless parameter.is_a?(Hash)
        next unless parameter['required'] == true
        # Headers (including auth keys) are fixed in the request template, not asked from the customer.
        next if %w[header body].include?(parameter['in'])

        [parameter['name'], parameter['description']].compact.join(': ')
      end
      parameter_hints += body_fields[:required]
      instruction = [operation['description'].presence, summary,
                     parameter_hints.any? ? "Required: #{parameter_hints.join(', ')}" : nil]
                    .compact.join("\n").truncate(2000)
      {
        name: operation_name(method, path, operation),
        description: summary.truncate(1000),
        method: method.upcase,
        destructive: destructive_operation?(method, operation),
        url: url,
        headers: headers,
        body: body,
        optional_body_fields: body_fields[:optional],
        instruction: instruction,
        header_parameters: parameters.filter_map { |parameter| parameter['name'].to_s if parameter['in'] == 'header' },
        output_instruction: summary.truncate(1000)
      }
    end

    # Returns the request body schema (or {} when the body exists but has no usable schema); nil when there is no body.
    def body_schema(spec, operation, parameters)
      request_body = resolve_reference(spec, operation['requestBody'])
      if request_body.is_a?(Hash)
        content = request_body['content'].is_a?(Hash) ? request_body['content'] : {}
        media = content['application/json'] || content.values.first
        return media.is_a?(Hash) && media['schema'].is_a?(Hash) ? media['schema'] : {}
      end

      body_parameter = parameters.find { |parameter| parameter['in'] == 'body' }
      return nil unless body_parameter

      body_parameter['schema'].is_a?(Hash) ? body_parameter['schema'] : {}
    end

    # Turns an object schema into a JSON body whose fields are placeholders the AI fills in.
    # Schemas without named properties fall back to a single {data} placeholder.
    def body_template(spec, schema)
      properties, required = object_properties(spec, schema)
      names = properties.keys.map(&:to_s).grep(/\A[A-Za-z0-9_]+\z/)
      return ['{data}', { required: [], optional: [] }] if names.empty?

      lines = names.map do |name|
        property = resolve_reference(spec, properties[name])
        quoted = property.is_a?(Hash) && property['type'].to_s == 'string'
        "  \"#{name}\": #{quoted ? "\"{#{name}}\"" : "{#{name}}"}"
      end
      ["{\n#{lines.join(",\n")}\n}", { required: names & required, optional: names - required }]
    end

    def object_properties(spec, schema, depth = 0)
      schema = resolve_reference(spec, schema)
      return [{}, []] unless schema.is_a?(Hash) && depth < 5

      properties = schema['properties'].is_a?(Hash) ? schema['properties'].dup : {}
      required = Array(schema['required']).map(&:to_s)
      Array(schema['allOf']).each do |part|
        sub_properties, sub_required = object_properties(spec, part, depth + 1)
        properties.merge!(sub_properties)
        required |= sub_required
      end
      [properties, required]
    end

    # Auth is added only to operations that require it: an operation-level `security` overrides the document-level
    # one (an empty list means public). Documents declaring no security at all keep the admin's auth on every API.
    def auth_needed?(spec, operation)
      requirements = operation.key?('security') ? operation['security'] : spec['security']
      return true if requirements.nil?

      requirements = Array(requirements)
      requirements.any? && requirements.all? { |item| item.is_a?(Hash) && item.any? }
    end

    def apply_auth_headers(headers)
      return headers unless @import.auth_enabled? && @import.auth_type == 'header'
      return headers if @import.auth_name.blank? || @import.auth_placeholder.blank?

      value = [@import.auth_prefix.to_s.strip, @import.auth_placeholder].compact_blank.join(' ')
      headers[@import.auth_name] = value
      headers
    end

    def apply_auth_query(query)
      return query unless @import.auth_enabled? && @import.auth_type == 'query'
      return query if @import.auth_name.blank?

      query << @import.auth_name unless query.include?(@import.auth_name)
      query
    end

    def query_parameter_value(name, auth)
      if auth && @import.auth_enabled? && @import.auth_type == 'query' && name == @import.auth_name &&
         @import.auth_placeholder.present?
        @import.auth_placeholder
      else
        "{#{name}}"
      end
    end

    def apply_auth_body(body)
      return body unless body.present? && @import.auth_enabled? && @import.auth_type == 'body'

      @import.auth_body_template.presence || body
    end

    # OpenAPI/Swagger specs often keep shared parameters behind local $refs.
    # Resolve those references so required phone/header parameters survive import.
    def resolve_parameters(spec, parameters)
      parameters.filter_map do |parameter|
        resolved = resolve_reference(spec, parameter)
        resolved if resolved.is_a?(Hash)
      end
    end

    def resolve_reference(spec, node)
      ref = node.is_a?(Hash) ? node['$ref'].to_s : ''
      return node unless ref.start_with?('#/')

      ref.delete_prefix('#/').split('/').reduce(spec) do |memo, key|
        memo.is_a?(Hash) ? memo[key] : nil
      end
    rescue StandardError
      nil
    end

    def destructive_operation?(method, operation)
      method.to_s.upcase == 'DELETE' || operation['x-destructive'] == true || operation['x-requires-confirmation'] == true
    end

    def operation_name(method, path, operation)
      raw = operation['operationId'].presence || "#{method}_#{path}"
      raw = raw.to_s.gsub(/[^A-Za-z0-9_]+/, '_').gsub(/\A_+|_+\z/, '')
      raw = "#{method}_api" if raw.blank?
      raw.first(100)
    end

    def new_operation_count(operations)
      existing = AiToolsSpokeConfig.where(account_id: @account_id).pluck(:name).to_set
      operations.count { |operation| !existing.include?(operation[:name]) }
    end

    def upsert_operation(operation)
      name = unique_name(operation[:name])
      record = AiToolsSpokeConfig.find_or_initialize_by(account_id: @account_id, name: name)
      record.assign_attributes(
        description: operation[:description],
        parameters: parameters_for(operation),
        required_parameters: parameters_for(operation).keys - ['data'] - operation[:optional_body_fields].to_a,
        api_template: AiTools::SpokeTemplate.build(
          method: operation[:method], url: operation[:url],
          headers: operation[:headers], body: operation[:body]
        ),
        output_template: nil,
        source: @import.spec_type,
        import_id: @import.id
      )
      record.is_destructive = true if operation[:destructive]
      # These three fields are admin-owned after the first import. Re-syncing
      # refreshes the API description/template but must not discard AI tuning.
      if record.new_record?
        record.is_active = true
        record.assign_attributes(
          ai_intent_instruction: operation[:description],
          ai_data_request_instruction: operation[:instruction],
          ai_output_instruction: operation[:output_instruction]
        )
      end
      strip_header_hints(record, operation[:header_parameters]) unless record.new_record?
      record.save!
      record
    end

    # Older imports listed header parameters (e.g. an API key) in the "Required:" line of the data request
    # instruction. Remove only those entries and leave the admin's own wording untouched.
    def strip_header_hints(record, header_names)
      text = record.ai_data_request_instruction.to_s
      return if header_names.blank? || text.blank?

      cleaned = text.lines.filter_map do |line|
        next line unless line.strip.start_with?('Required:')

        kept = line.strip.delete_prefix('Required:').split(/,\s*(?=[A-Za-z0-9_.\-]+:)/).reject do |entry|
          header_names.include?(entry.strip.split(':').first.to_s.strip)
        end
        kept.any? ? "Required: #{kept.map(&:strip).join(', ')}\n" : nil
      end.join.strip
      record.ai_data_request_instruction = cleaned if cleaned != text.strip
    end

    # Header placeholders (including auth headers) stay in Headers only; URL and
    # body placeholders become parameters that the AI fills in. Global variables
    # such as the auth token are resolved at runtime, so they are not parameters.
    def parameters_for(operation)
      names = AiTools::SpokeRequest.placeholders(operation[:url], operation[:body])
      names -= [@import.auth_global_var_name.to_s]
      names.index_with { '' }
    end

    def unique_name(base)
      name = base
      existing = AiToolsSpokeConfig.where(account_id: @account_id)
                               .where.not(import_id: @import.id).pluck(:name).to_set
      existing.merge(@used_names || [])
      index = 2
      while existing.include?(name)
        name = "#{base}_#{index}".first(100)
        index += 1
      end
      @used_names&.add(name)
      name
    end
  end
end
