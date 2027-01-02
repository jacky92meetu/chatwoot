# Builds the LLM HTTP client for one model role (intent, chat, embedding, gap) from the
# per-account `modelProviders` setting. Roles without an entry use the account OpenRouter
# key/base URL (hub setting, then server ENV), which is the default behaviour.
class Ai::LlmClients
  OPENAI_BASE_URL = 'https://api.openai.com/v1'.freeze

  class << self
    def for(cfg, role, account_id: nil)
      debug = cfg[:settings].to_h['is_debug'] == true
      entry = cfg[:model_providers].to_h[role.to_s].to_h
      # Deep research inherits the knowledge-gap provider until a provider/base URL/key/routing
      # is explicitly configured for it. Saving only a deep model leaves the inheritance intact.
      entry = cfg[:model_providers].to_h['gap'].to_h if role.to_s == 'deep' && deep_inherits_gap?(entry)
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

    private

    def deep_inherits_gap?(entry)
      return true if entry.empty?

      entry['provider'].to_s == 'openrouter' && entry['api_key'].blank? && entry['base_url'].blank? &&
        entry['routing'].to_s.in?(['', 'default'])
    end
  end
end
