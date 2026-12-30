# Master per-account switch that pauses all AI execution and background
# processing without changing any existing AI configuration or usage counters.
module Ai
  class Availability
    NAME = 'aiAccountEnabled'.freeze
    DESCRIPTION = 'Master switch for all AI features and background processing for this account.'.freeze
    DISABLED_MESSAGE = 'AI features are currently disabled for this account. Please contact your administrator for assistance.'.freeze

    class DisabledError < StandardError; end

    class << self
      def enabled?(account_id)
        HubSettingStore.effective_value(account_id, NAME, default: true) != false
      rescue StandardError
        true
      end

      def disabled?(account_id)
        !enabled?(account_id)
      end

      def ensure!(account_id)
        raise DisabledError, DISABLED_MESSAGE if disabled?(account_id)

        true
      end

      def update!(account_id, enabled:)
        flag = ActiveModel::Type::Boolean.new.cast(enabled) == true
        HubSettingStore.write_value!(account_id, NAME, flag, description: DESCRIPTION)
        enabled?(account_id)
      end

      def payload(account_id)
        { ai_enabled: enabled?(account_id) }
      end
    end
  end
end
