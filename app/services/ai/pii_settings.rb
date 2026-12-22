# Reads the per-account `piiGuardEnabled` hub setting. PII Guard is opt-in: missing or false means disabled.
module Ai
  class PiiSettings
    NAME = 'piiGuardEnabled'.freeze

    def self.enabled?(account_id)
      row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME, is_active: true)
      return false unless row

      config = row.value.presence || row.default_value
      config.to_h['value'] == true
    end

    def self.payload(account_id)
      { pii_guard_enabled: enabled?(account_id) }
    end

    def self.update!(account_id, enabled:)
      HubSettingStore.write_value!(account_id, NAME, ActiveModel::Type::Boolean.new.cast(enabled) == true,
                                   description: 'Redact personal data from customer messages before they are sent to the LLM.')
      payload(account_id)
    end
  end
end
