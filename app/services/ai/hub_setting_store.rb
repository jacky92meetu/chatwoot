# Small helpers for reading/writing individual AiToolsHubConfig rows. UI services
# use these helpers so the existing HubConfig/router readers keep working.
module Ai
  module HubSettingStore
    module_function

    def row(account_id, config_type, name)
      AiToolsHubConfig.find_by(account_id: account_id, config_type: config_type, name: name)
    end

    def config_for(row)
      return {} unless row

      (row.value.presence || row.default_value).to_h
    end

    def effective_value(account_id, name, default: nil, config_type: 'setting')
      config = config_for(row(account_id, config_type, name))
      config.key?('value') ? config['value'] : default
    end

    def write_value!(account_id, name, value, description: nil, config_type: 'setting')
      record = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: config_type, name: name)
      current = config_for(record)
      config = current.merge('name' => name, 'type' => config_type, 'value' => value)
      attrs = { value: config, default_value: record.default_value.presence || config, is_active: true }
      attrs[:description] = description if description.present?
      record.update!(attrs)
      record
    end

    def entries(input)
      case input
      when Array
        input.map { |entry| entry_hash(entry) }
      when Hash
        input.to_h.map do |key, entry|
          attrs = entry_hash(entry)
          attrs['name'] = attrs['name'].presence || key.to_s if attrs.is_a?(Hash)
          attrs
        end
      else
        []
      end
    end

    def entry_hash(entry)
      return entry.to_unsafe_h if entry.respond_to?(:to_unsafe_h)
      return entry.to_h if entry.respond_to?(:to_h) && !entry.is_a?(String)

      {}
    end
  end
end