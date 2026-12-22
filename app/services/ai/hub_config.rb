# Loads the merged per-account hub configuration that drives the AI reply routing.
# Ports the old ai_tools "Hub Config" workflow + the "Load hub config rows" SQL into one query-free pass.
module Ai
  class HubConfig
    def self.load(account_id)
      new(account_id).load
    end

    def initialize(account_id)
      @account_id = account_id
    end

    def load
      route = AiToolsTenantRoute.where(account_id: @account_id, is_active: true).first
      raise "No active tenant route for Chatwoot account #{@account_id}" unless route

      rules = AiToolsHubConfig.where(account_id: @account_id, is_active: true)
                          .order(:config_type, :name)
                          .map { |r| (r.value.presence || r.default_value).merge('type' => r.config_type, 'name' => r.name, 'id' => r.id) }
      of = ->(type) { rules.select { |r| r['type'] == type } }

      rule_intents = AiToolsAiIntentRule.where(account_id: @account_id, is_active: true).map(&:to_router_intent)
      intents = (of.call('intent') + rule_intents).sort_by { |intent| intent['name'].to_s }
      rag_config = of.call('rag_engine').first || {}
      setting_rules = of.call('setting')
      all_settings = setting_rules.to_h { |s| [s['name'], s['value']] }
      model_providers = all_settings[Ai::ModelProviders::NAME].to_h
      settings = all_settings.except(Ai::ModelProviders::NAME)
      ai_bot_setting = setting_rules.find { |s| s['name'] == 'aiBotEnabled' } || {}
      all_sources = AiToolsRagSource.where(account_id: @account_id).order(:name).map do |source|
        source.config.merge('type' => 'rag_site', 'name' => source.name, 'id' => source.id, 'is_active' => source.is_active)
      end
      rag_sites = all_sources.select { |s| s['is_active'] != false }
      source_key_for = ->(source) { source['source_key'].presence || source['url'].presence || "file://#{source['id']}" }
      search_sites = rag_sites.reject { |s| s['enabled'] == false }
      pages_by_file = file_page_urls(@account_id)
      sites = search_sites.flat_map do |source|
        entry = source.merge('source_key' => source_key_for.call(source))
        pages = (source['source_type'].presence || 'website') == 'file' ? pages_by_file[entry['source_key']] : nil
        pages.present? ? pages.map { |url| entry.merge('source_key' => url) } : [entry]
      end
      # Frozen sources keep their chunks and stay searchable, but a full re-index skips crawling them.
      reindex_sites = search_sites.reject { |s| s['reindex_enabled'] == false }
                                  .map { |source| source.merge('source_key' => source_key_for.call(source)) }
      file_source_keys = all_sources.select { |s| (s['source_type'].presence || 'website') == 'file' }
                                    .map { |s| source_key_for.call(s) }
      file_page_keys = pages_by_file.values.flatten
      # Inactive or frozen sources must survive the website/URL index swap so reactivation needs no re-embedding.
      preserved_site_keys = all_sources.select do |s|
        s['is_active'] == false || s['enabled'] == false || s['reindex_enabled'] == false
      end.map { |s| source_key_for.call(s) }
      preserved_site_keys = (preserved_site_keys + file_source_keys + file_page_keys).uniq
      all_global_vars = AiToolsHubGlobalVar.where(account_id: @account_id, is_active: true).to_h { |v| [v.name, v.value] }
      openrouter_key = settings['openrouterApiKey'].presence || all_global_vars['openrouterApiKey']
      openrouter_base = settings['openrouterBaseUrl'].presence || all_global_vars['openrouterBaseUrl']

      {
        account_id: @account_id,
        intents: intents,
        default_intent: (intents.find { |i| i['default'] } || intents.first || {}).fetch('name', 'simple_chat'),
        spokes: of.call('spoke').reject { |s| s['enabled'] == false }.to_h { |s| [s['name'], s] },
        sites: sites,
        reindex_sites: reindex_sites,
        file_source_keys: file_source_keys,
        preserved_site_keys: preserved_site_keys,
        intent_model: of.call('model').find { |m| m['role'] == 'intent' && m['enabled'] != false },
        messages: of.call('message').to_h { |m| [m['name'], { 'intent' => m['intent'].to_s, 'fallback' => m['fallback'] || m['text'] || '' }] },
        instructions: of.call('instruction').to_h { |i| [i['name'], i['text']] },
        report: of.call('report').first,
        ai_tools_rag: rag_config,
        settings: settings,
        model_providers: model_providers,
        ai_show_name: ai_bot_setting['showName'].to_s,
        global_vars: all_global_vars.except('openrouterApiKey', 'openrouterBaseUrl'),
        openrouter: {
          api_key: openrouter_key.presence || settings['openrouterApiKey'],
          base_url: openrouter_base.presence || settings['openrouterBaseUrl']
        },
        spoke_configs: AiToolsSpokeConfig.where(account_id: @account_id).active.includes(:spoke_import)
                                    .select(&:usable?).to_h { |s| [s.name, spoke_row(s)] },
        tenant: {
          chatwoot_base_url: route.chatwoot_base_url,
          bot_api_token: route.bot_api_token,
          agent_api_token: route.agent_api_token
        }
      }
    end

    # Prefixes the AI display name configured on the aiBotEnabled hub setting.
    # Used for every AI-authored message; returns the reply untouched when unset.
    def self.reply_with_show_name(reply, cfg)
      name = cfg.to_h[:ai_show_name].to_s.strip
      text = reply.to_s
      return reply if name.blank? || text.blank?
      return text if text.start_with?("#{name}\n")

      "#{name}\n#{text}"
    end

    private

    # File RAG pages are stored with a stable `#page=N` suffix. Search must use
    # those exact page keys, otherwise a page-level PDF index is invisible to RAG.
    def file_page_urls(account_id)
      rows = AiToolsRagRun.connection.select_values(
        AiToolsRagRun.sanitize_sql_array(
          ['SELECT url FROM ai_tools_rag_pages WHERE account_id = ? AND url LIKE ?', account_id, 'file://%#page=%']
        )
      )
      rows.group_by { |url| url.split('#page=').first }
    end

    def spoke_row(spoke)
      spoke.as_json(only: %w[name description ai_intent_instruction parameters required_parameters api_template response_template output_template
                            ai_data_request_instruction ai_output_instruction is_destructive]).merge('auth_vars' => spoke.auth_vars)
    end
  end
end
