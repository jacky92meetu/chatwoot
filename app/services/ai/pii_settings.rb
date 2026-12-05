# Reads the per-account `piiGuardEnabled` hub setting. PII Guard is opt-in: missing or false means disabled.
module Ai
  class PiiSettings
    NAME = 'piiGuardEnabled'.freeze

    def self.enabled?(account_id)
      row = N8nHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME, is_active: true)
      return false unless row

      config = row.value.presence || row.default_value
      config.to_h['value'] == true
    end
  end
end
