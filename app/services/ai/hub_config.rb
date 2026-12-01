# Loads the merged per-account hub configuration that drives the AI reply routing.
# Ports the old n8n "Hub Config" workflow + the "Load hub config rows" SQL into one query-free pass.
module Ai
  class HubConfig
    def self.load(account_id)
      new(account_id).load
    end

    def initialize(account_id)
      @account_id = account_id
    end

    def load
      route = N8nTenantRoute.where(account_id: @account_id, is_active: true).first
      raise "No active tenant route for Chatwoot account #{@account_id}" unless route

      rules = N8nHubConfig.where(account_id: @account_id, is_active: true)
                          .order(:config_type, :name)
                          .map { |r| (r.value.presence || r.default_value).merge('type' => r.config_type, 'name' => r.name) }
      of = ->(type) { rules.select { |r| r['type'] == type } }

      intents = of.call('intent')
      rag_config = of.call('rag_engine').first || {}
      settings = of.call('setting').to_h { |s| [s['name'], s['value']] }
      all_global_vars = N8nHubGlobalVar.where(account_id: @account_id, is_active: true).to_h { |v| [v.name, v.value] }
      openrouter_key = all_global_vars['openrouterApiKey']
      openrouter_base = all_global_vars['openrouterBaseUrl']

      {
        account_id: @account_id,
        intents: intents,
        default_intent: (intents.find { |i| i['default'] } || intents.first || {}).fetch('name', 'simple_chat'),
        spokes: of.call('spoke').reject { |s| s['enabled'] == false }.to_h { |s| [s['name'], s] },
        sites: of.call('rag_site').reject { |s| s['enabled'] == false },
        intent_model: of.call('model').find { |m| m['role'] == 'intent' && m['enabled'] != false },
        messages: of.call('message').to_h { |m| [m['name'], { 'intent' => m['intent'].to_s, 'fallback' => m['fallback'] || m['text'] || '' }] },
        instructions: of.call('instruction').to_h { |i| [i['name'], i['text']] },
        report: of.call('report').first,
        n8n_rag: rag_config,
        settings: settings,
        global_vars: all_global_vars.except('openrouterApiKey'),
        openrouter: {
          api_key: openrouter_key.presence || settings['openrouterApiKey'],
          base_url: openrouter_base.presence || settings['openrouterBaseUrl']
        },
        spoke_configs: N8nSpokeConfig.where(account_id: @account_id).where.not(is_active: false).to_h { |s| [s.name, spoke_row(s)] },
        tenant: {
          chatwoot_base_url: route.chatwoot_base_url,
          bot_api_token: route.bot_api_token,
          agent_api_token: route.agent_api_token
        }
      }
    end

    private

    def spoke_row(spoke)
      spoke.as_json(only: %w[name description parameters api_template response_template output_template
                            ai_data_request_instruction ai_output_instruction])
    end
  end
end
