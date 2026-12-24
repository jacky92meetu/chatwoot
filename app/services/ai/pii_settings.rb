# PII Guard has two opt-in switches: a SuperAdmin feature gate and a per-account switch managed by the account admin.
# Both are false/missing by default, and PII Guard only runs when both are enabled.
module Ai
  class PiiSettings
    FEATURE_NAME = 'piiGuardFeatureEnabled'.freeze
    NAME = 'piiGuardEnabled'.freeze

    class << self
      def feature_enabled?(account_id)
        setting?(account_id, FEATURE_NAME)
      end

      def account_enabled?(account_id)
        setting?(account_id, NAME)
      end

      def enabled?(account_id)
        feature_enabled?(account_id) && account_enabled?(account_id)
      end

      def payload(account_id)
        { pii_guard_enabled: account_enabled?(account_id),
          pii_guard_feature_enabled: feature_enabled?(account_id),
          pii_guard_active: enabled?(account_id) }
      end

      def update!(account_id, enabled:)
        write_setting!(account_id, NAME, ActiveModel::Type::Boolean.new.cast(enabled) == true,
                       description: 'Redact personal data from customer messages before they are sent to the LLM.')
        payload(account_id)
      end

      def update_feature!(account_id, enabled:)
        write_setting!(account_id, FEATURE_NAME, ActiveModel::Type::Boolean.new.cast(enabled) == true,
                       description: 'SuperAdmin switch that makes PII Guard available to the account admin.')
        payload(account_id)
      end

      private

      def setting?(account_id, name)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: name, is_active: true)
        return false unless row

        (row.value.presence || row.default_value).to_h['value'] == true
      end

      def write_setting!(account_id, name, value, description:)
        HubSettingStore.write_value!(account_id, name, value, description: description)
      end
    end
  end
end
