# AI-only mode is the hub setting `handoffEnabled` turned off: customers are never passed to a human agent.
module Ai
  class HandoffSettings
    NAME = 'handoffEnabled'.freeze
    DESCRIPTION = 'When off, the AI assistant handles every message and never hands the conversation to a human agent.'.freeze

    def self.ai_only?(account_id)
      row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME, is_active: true)
      return false unless row

      row.value.presence.to_h.fetch('value', row.default_value.to_h['value']) == false
    end

    def self.update!(account_id, ai_only)
      value = !ai_only
      row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: NAME)
      config = { 'name' => NAME, 'type' => 'setting', 'value' => value }
      row.update!(value: config, default_value: config, is_active: true, description: DESCRIPTION)
      payload(account_id)
    end

    def self.payload(account_id)
      { ai_only_mode: ai_only?(account_id) }
    end
  end
end
