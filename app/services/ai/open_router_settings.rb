# Per-account OpenRouter API key / base URL settings stored as hub setting rows.
module Ai
  class OpenRouterSettings
    KEY_NAME = 'openrouterApiKey'.freeze
    URL_NAME = 'openrouterBaseUrl'.freeze

    class << self
      def payload(account_id)
        key = HubSettingStore.effective_value(account_id, KEY_NAME, default: '').to_s
        url = HubSettingStore.effective_value(account_id, URL_NAME, default: '').to_s
        { api_key_configured: key.present?, base_url: url }
      end

      def update!(account_id, api_key: nil, base_url: nil, clear: false)
        if ActiveModel::Type::Boolean.new.cast(clear)
          HubSettingStore.write_value!(account_id, KEY_NAME, '', description: 'Per-account OpenRouter API key (BYOK)')
          HubSettingStore.write_value!(account_id, URL_NAME, '', description: 'Per-account OpenRouter base URL')
        else
          key = api_key.to_s.strip
          url = base_url.to_s.strip
          if key.present?
            HubSettingStore.write_value!(account_id, KEY_NAME, key, description: 'Per-account OpenRouter API key (BYOK)')
          end
          if url.present?
            HubSettingStore.write_value!(account_id, URL_NAME, url, description: 'Per-account OpenRouter base URL')
          end
        end
        payload(account_id)
      end
    end
  end
end