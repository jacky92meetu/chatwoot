require 'net/http'
require 'uri'
require 'json'
require 'yaml'
require 'set'

module N8n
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
      N8nSpokeImport.transaction do
        desired_names = []
        @used_names = Set.new
        N8n::Limits.check!(@account_id, 'spokes', adding: new_operation_count(operations))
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

    private

    def load_spec
      url = @import.url.to_s
      raise Error, 'Import URL must be a public http(s) URL.' unless N8n::SpokeUrlGuard.allowed?(url, account_id: @account_id)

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
      parameters = Array(path_item['parameters']) + Array(operation['parameters'])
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

      url = "#{base}#{path}"
      query.each_with_index do |name, index|
        url += "#{index.zero? && !url.include?('?') ? '?' : '&'}#{name}={#{name}}"
      end

      body = nil
      if operation['requestBody'].is_a?(Hash)
        body = '{data}'
        headers['Content-Type'] = 'application/json'
      elsif parameters.any? { |parameter| parameter.is_a?(Hash) && parameter['in'] == 'body' }
        body = '{data}'
        headers['Content-Type'] = 'application/json'
      end

      summary = operation['summary'].presence || operation['description'].presence || "#{method.upcase} #{path}"
      parameter_hints = parameters.filter_map do |parameter|
        next unless parameter.is_a?(Hash)
        next unless parameter['required'] == true

        [parameter['name'], parameter['description']].compact.join(': ')
      end
      instruction = [operation['description'].presence, summary,
                     parameter_hints.any? ? "Required: #{parameter_hints.join(', ')}" : nil]
                    .compact.join("\n").truncate(2000)
      {
        name: operation_name(method, path, operation),
        description: summary.truncate(1000),
        method: method.upcase,
        url: url,
        headers: headers,
        body: body,
        instruction: instruction,
        output_instruction: summary.truncate(1000)
      }
    end

    def operation_name(method, path, operation)
      raw = operation['operationId'].presence || "#{method}_#{path}"
      raw = raw.to_s.gsub(/[^A-Za-z0-9_]+/, '_').gsub(/\A_+|_+\z/, '')
      raw = "#{method}_api" if raw.blank?
      raw.first(100)
    end

    def new_operation_count(operations)
      existing = N8nSpokeConfig.where(account_id: @account_id).pluck(:name).to_set
      operations.count { |operation| !existing.include?(operation[:name]) }
    end

    def upsert_operation(operation)
      name = unique_name(operation[:name])
      record = N8nSpokeConfig.find_or_initialize_by(account_id: @account_id, name: name)
      record.assign_attributes(
        description: operation[:description],
        parameters: {},
        api_template: N8n::SpokeTemplate.build(
          method: operation[:method], url: operation[:url],
          headers: operation[:headers], body: operation[:body]
        ),
        output_template: nil,
        ai_data_request_instruction: operation[:instruction],
        ai_output_instruction: operation[:output_instruction],
        is_active: true,
        source: @import.spec_type,
        import_id: @import.id
      )
      record.save!
      record
    end

    def unique_name(base)
      name = base
      existing = N8nSpokeConfig.where(account_id: @account_id)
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

