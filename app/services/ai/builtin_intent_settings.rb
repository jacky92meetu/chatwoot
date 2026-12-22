# Built-in router intents stored as legacy `intent` hub config rows (greeting,
# handoff, simple_chat). User-defined keyword rules live in AiToolsAiIntentRule.
module Ai
  class BuiltinIntentSettings
    ORDER = %w[greeting handoff simple_chat].freeze

    class InvalidError < StandardError; end

    class << self
      def payload(account_id)
        rows = AiToolsHubConfig.where(account_id: account_id, config_type: 'intent').order(:name).to_a
        intents = rows.map { |row| serialize(row) }.sort_by { |entry| [ORDER.index(entry[:name]) || 99, entry[:name]] }
        { intents: intents }
      end

      def update!(account_id, intents)
        rows = AiToolsHubConfig.where(account_id: account_id, config_type: 'intent').index_by(&:name)
        updated = 0
        HubSettingStore.entries(intents).each do |entry|
          attrs = entry.stringify_keys
          row = rows[attrs['name'].to_s]
          raise InvalidError, "Unknown built-in intent: #{attrs['name']}" unless row

          keywords = Array(attrs['keywords']).map { |keyword| keyword.to_s.strip.downcase }.compact_blank.uniq.first(500)
          config = HubSettingStore.config_for(row).merge(
            'name' => row.name, 'type' => 'intent',
            'description' => attrs['description'].to_s.strip.first(2000),
            'keywords' => keywords
          )
          if attrs.key?('directMessage')
            direct = attrs['directMessage'].to_s.strip.first(120)
            direct.present? ? config['directMessage'] = direct : config.delete('directMessage')
          end
          active = attrs.key?('is_active') ? ActiveModel::Type::Boolean.new.cast(attrs['is_active']) == true : row.is_active
          row.update!(value: config, is_active: active)
          updated += 1
        end
        raise InvalidError, 'No built-in intents supplied.' if updated.zero?

        payload(account_id)
      end

      private

      def serialize(row)
        config = HubSettingStore.config_for(row)
        { name: row.name, description: config['description'].to_s, keywords: Array(config['keywords']),
          directMessage: config['directMessage'].to_s, is_active: row.is_active }
      end
    end
  end
end