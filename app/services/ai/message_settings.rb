# Editable router message templates stored as `message` hub config rows.
module Ai
  class MessageSettings
    ORDER = %w[greeting handoff handoffConfirm fallback cannotHelp noAgentAvailable aiDisclaimer creditExhausted].freeze

    class InvalidError < StandardError; end

    class << self
      def payload(account_id)
        rows = AiToolsHubConfig.where(account_id: account_id, config_type: 'message').order(:name).to_a
        messages = rows.map { |row| serialize(row) }.sort_by { |entry| [ORDER.index(entry[:name]) || 99, entry[:name]] }
        { messages: messages }
      end

      def update!(account_id, messages)
        rows = AiToolsHubConfig.where(account_id: account_id, config_type: 'message').index_by(&:name)
        updated = 0
        HubSettingStore.entries(messages).each do |entry|
          attrs = entry.stringify_keys
          row = rows[attrs['name'].to_s]
          raise InvalidError, "Unknown message: #{attrs['name']}" unless row

          config = HubSettingStore.config_for(row).merge(
            'name' => row.name, 'type' => 'message',
            'intent' => attrs['intent'].to_s.strip.first(2000),
            'fallback' => attrs['fallback'].to_s.strip.first(4000)
          )
          active = attrs.key?('is_active') ? ActiveModel::Type::Boolean.new.cast(attrs['is_active']) == true : row.is_active
          row.update!(value: config, is_active: active)
          updated += 1
        end
        raise InvalidError, 'No messages supplied.' if updated.zero?

        payload(account_id)
      end

      private

      def serialize(row)
        config = HubSettingStore.config_for(row)
        { name: row.name, intent: config['intent'].to_s, fallback: config['fallback'].to_s, is_active: row.is_active }
      end
    end
  end
end