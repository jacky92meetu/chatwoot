# Builds the LLM HTTP client for one model role (intent, chat, embedding, gap) from the
# per-account `modelProviders` setting. Roles without an entry use the account OpenRouter
# key/base URL (hub setting, then server ENV), which is the default behaviour.
class Ai::LlmClients
  OPENAI_BASE_URL = 'https://api.openai.com/v1'.freeze

  class << self
    def for(cfg, role, debug: false, account_id: nil)
      entry = cfg[:model_providers].to_h[role.to_s].to_h
      provider = entry['provider'].presence || 'openrouter'
      default = cfg[:openrouter].to_h
      openrouter = provider == 'openrouter'
      api_key = entry['api_key'].presence || (openrouter ? default[:api_key] : nil)
      raise Ai::OpenRouter::Error, "No API key configured for the #{role} model (#{provider})" if api_key.blank? && !openrouter

      base_url = entry['base_url'].presence || (openrouter ? default[:base_url] : nil)
      base_url ||= OPENAI_BASE_URL if provider == 'openai'
      Ai::OpenRouter.new(api_key: api_key, base_url: base_url, debug: debug, account_id: account_id,
                         routing: openrouter ? entry['routing'] : nil, role: role.to_s)
    end
  end
end
