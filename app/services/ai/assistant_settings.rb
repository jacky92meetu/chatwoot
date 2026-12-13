# Per-account AI assistant identity and global instructions, shared by the
# account settings page and the Hub Router.
module Ai
  class AssistantSettings
    SHOW_NAME_SETTING = 'aiBotEnabled'.freeze
    PROMPT_SETTING = 'global_system_prompt'.freeze
    DEFAULT_PROMPT = 'You are the customer support AI assistant replying on WhatsApp. Reply in the same language the customer used. Be short, friendly and helpful, and never invent prices, dates, links or contact details.'.freeze

    class InvalidError < StandardError; end

    class << self
      def payload(account_id)
        { show_name: show_name(account_id), global_system_prompt: global_system_prompt(account_id),
          default_prompt: DEFAULT_PROMPT }
      end

      def show_name(account_id)
        row = N8nHubConfig.find_by(account_id: account_id, config_type: 'setting', name: SHOW_NAME_SETTING)
        value = row && (row.value.presence || row.default_value)
        value.to_h['showName'].to_s
      end

      def global_system_prompt(account_id)
        row = N8nHubConfig.find_by(account_id: account_id, config_type: 'instruction', name: PROMPT_SETTING)
        value = row && (row.value.presence || row.default_value)
        value.to_h['text'].to_s.presence || DEFAULT_PROMPT
      end

      def update!(account_id, show_name:, global_system_prompt:)
        name = show_name.to_s.strip.first(80)
        prompt = global_system_prompt.to_s.strip.first(8_000)
        raise InvalidError, 'The global system prompt cannot be blank.' if prompt.blank?

        write_show_name!(account_id, name)
        write_prompt!(account_id, prompt)
        payload(account_id)
      end

      private

      def write_show_name!(account_id, name)
        row = N8nHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: SHOW_NAME_SETTING)
        current = (row.value.presence || row.default_value).to_h
        config = current.merge('name' => SHOW_NAME_SETTING, 'type' => 'setting',
                               'value' => current.fetch('value', true) != false, 'showName' => name)
        row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
      end

      def write_prompt!(account_id, prompt)
        row = N8nHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'instruction', name: PROMPT_SETTING)
        current = (row.value.presence || row.default_value).to_h
        config = current.merge('name' => PROMPT_SETTING, 'type' => 'instruction', 'text' => prompt)
        row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
      end
    end
  end
end
