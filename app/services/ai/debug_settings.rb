# Per-account AI debug logging setting stored as the `is_debug` hub setting.
module Ai
  class DebugSettings
    NAME = 'is_debug'.freeze
    DESCRIPTION = 'Enables verbose AI model request/response logging for troubleshooting.'

    class << self
      def enabled?(account_id)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME, is_active: true)
        return false unless row

        (row.value.presence || row.default_value).to_h['value'] == true
      end

      def payload(account_id)
        { is_debug: enabled?(account_id) }
      end

      def update!(account_id, enabled:)
        HubSettingStore.write_value!(account_id, NAME, ActiveModel::Type::Boolean.new.cast(enabled) == true,
                                     description: DESCRIPTION)
        payload(account_id)
      end
    end
  end
end
