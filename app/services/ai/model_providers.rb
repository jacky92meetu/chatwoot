# Per-role LLM provider, API key and OpenRouter routing, stored in the `modelProviders` hub
# setting, plus the `rag_engine` embedding/chat model and topK. Only the super admin dashboard
# can read or change it; API keys are write-only and never returned.
class Ai::ModelProviders
  NAME = 'modelProviders'.freeze
  ROLES = %w[intent chat embedding contextual gap deep rerank vision media suggest].freeze
  PROVIDERS = %w[openrouter openai custom].freeze
  ROUTING = %w[default floor flex nitro].freeze
  MODEL_OVERRIDE_ROLES = %w[intent contextual rerank vision deep media suggest].freeze
  DEFAULT_CONTEXTUAL_MODEL = 'openai/gpt-6-luna'.freeze
  MAX_TOP_K = 50

  class InvalidError < StandardError; end

  class << self
    def roles(account_id)
      row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME)
      (row && (row.value.presence || row.default_value).to_h['value']).to_h
    end

    def payload(account_id)
      current = roles(account_id)
      rag = engine(account_id)
      {
        roles: ROLES.index_with { |role| public_entry(account_id, role, current[role].to_h, rag) },
        engine: rag.slice('embeddingModel', 'chatModel', 'topK', 'embeddingDimensions').merge(Ai::RagRetrievalSettings.resolve(rag)),
        providers: PROVIDERS, routing: ROUTING
      }
    end

    # Returns the saved payload plus whether changed embedding/indexing settings require a rebuild.
    def update!(account_id, roles: nil, engine: nil)
      before_embedding = embedding_signature(account_id)
      before_reindex = reindex_signature(account_id)
      save_roles!(account_id, roles.to_h) if roles.present?
      save_engine!(account_id, engine.to_h) if engine.present?
      save_gap_model!(account_id, roles.to_h['gap']) if roles.to_h['gap'].to_h.key?('model')
      clear_legacy_deep_model!(account_id) if roles.to_h['deep'].to_h.key?('model')
      payload(account_id).merge(
        embedding_changed: before_embedding != embedding_signature(account_id),
        reindex_required: before_reindex != reindex_signature(account_id)
      )
    end

    private

    def public_entry(account_id, role, entry, rag)
      { provider: entry['provider'].presence || 'openrouter', base_url: entry['base_url'].to_s,
        routing: entry['routing'].presence || 'default', has_key: entry['api_key'].present?,
        model: role_model(account_id, role, entry, rag), default_model: default_model(account_id, role, rag) }
    end

    def role_model(account_id, role, entry, rag)
      case role
      when 'chat' then rag['chatModel'].to_s
      when 'embedding' then rag['embeddingModel'].to_s
      when 'gap' then Ai::GapSettings.for(account_id)['model'].to_s
      when 'deep'
        entry['model'].to_s.presence || Ai::GapSettings.for(account_id)['deepModel'].to_s
      else entry['model'].to_s
      end
    end

    # What the role uses while no override is set.
    def default_model(account_id, role, rag)
      case role
      when 'intent' then intent_default_model(account_id)
      when 'gap', 'suggest' then rag['chatModel'].to_s
      when 'deep' then Ai::GapSettings.for(account_id)['model'].presence || rag['chatModel'].to_s
      when 'contextual' then DEFAULT_CONTEXTUAL_MODEL
      when 'rerank' then Ai::SpokeRouting::DEFAULT_RERANK_MODEL
      when 'vision' then Ai::RagImageSettings::DEFAULT_MODEL
      when 'media' then Ai::RagMediaSettings::DEFAULT_MODEL
      else ''
      end
    end

    def intent_default_model(account_id)
      rows = AiToolsHubConfig.where(account_id: account_id, config_type: 'model', is_active: true)
      rule = rows.map { |r| (r.value.presence || r.default_value).to_h }.find { |m| m['role'] == 'intent' && m['enabled'] != false }
      Array(rule.to_h['models']).first.to_s
    end

    def embedding_signature(account_id)
      [roles(account_id)['embedding'].to_h.slice('provider', 'base_url'), engine(account_id).slice('embeddingModel', 'embeddingDimensions')]
    end

    def reindex_signature(account_id)
      retrieval = Ai::RagRetrievalSettings.for(account_id)
      contextual_model = roles(account_id).to_h.dig('contextual', 'model').presence || DEFAULT_CONTEXTUAL_MODEL
      contextual_model = nil unless retrieval['contextualRetrievalEnabled']
      [embedding_signature(account_id), contextual_model,
       retrieval.slice('contextualRetrievalEnabled', 'chunkStrategy', 'chunkSize', 'chunkOverlap')]
    end

    def save_roles!(account_id, input)
      current = roles(account_id)
      ROLES.each do |role|
        next unless input.key?(role)

        current[role] = build_entry(account_id, role, input[role].to_h.stringify_keys, current[role].to_h)
      end
      row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: NAME)
      config = { 'name' => NAME, 'type' => 'setting', 'value' => current }
      row.update!(value: config, default_value: row.default_value.presence || { 'name' => NAME, 'type' => 'setting', 'value' => {} },
                  is_active: true)
    end

    def build_entry(account_id, role, input, existing)
      provider = input['provider'].presence || 'openrouter'
      raise InvalidError, "Unknown provider for #{role}" unless PROVIDERS.include?(provider)

      routing = input['routing'].presence || 'default'
      raise InvalidError, "Unknown routing for #{role}" unless ROUTING.include?(routing)

      base_url = input['base_url'].to_s.strip
      validate_base_url!(account_id, role, provider, base_url)
      api_key = key_for(input, existing)
      raise InvalidError, "An API key is required for #{role} (#{provider})" if provider != 'openrouter' && api_key.blank?

      { 'provider' => provider, 'base_url' => base_url, 'api_key' => api_key,
        'routing' => provider == 'openrouter' ? routing : 'default',
        'model' => MODEL_OVERRIDE_ROLES.include?(role) ? input['model'].to_s.strip : nil }.compact_blank
    end

    def key_for(input, existing)
      return nil if ActiveModel::Type::Boolean.new.cast(input['clear_key'])

      input['api_key'].to_s.strip.presence || existing['api_key']
    end

    def validate_base_url!(account_id, role, provider, base_url)
      raise InvalidError, "A base URL is required for #{role} (custom provider)" if provider == 'custom' && base_url.blank?
      return if base_url.blank?
      return if AiTools::SpokeUrlGuard.allowed?(base_url, account_id: account_id)

      raise InvalidError, "Base URL for #{role} must be a public http(s) address (or an allowed host)"
    end

    def engine(account_id)
      row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'rag_engine', is_active: true)
      row ? (row.value.presence || row.default_value).to_h : {}
    end

    def save_engine!(account_id, input)
      row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'rag_engine', is_active: true)
      raise InvalidError, 'This account has no RAG engine configuration yet' unless row

      value = (row.value.presence || row.default_value).to_h.dup
      %w[embeddingModel chatModel].each do |key|
        next unless input.key?(key)

        model = input[key].to_s.strip
        raise InvalidError, "#{key} cannot be blank" if model.blank?

        value[key] = model
      end
      if input.key?('embeddingDimensions')
        dimensions = input['embeddingDimensions'].to_s
        raise InvalidError, 'embeddingDimensions must be 0 or 1024' unless %w[0 1024].include?(dimensions)

        value['embeddingDimensions'] = dimensions.to_i
      end
      value['topK'] = top_k(input['topK']) if input.key?('topK')
      value = Ai::RagRetrievalSettings.apply(value, input) if input.keys.any? { |key| Ai::RagRetrievalSettings::KEYS.include?(key.to_s) }
      row.update!(value: value)
    rescue Ai::RagRetrievalSettings::InvalidError => e
      raise InvalidError, e.message
    end

    def save_gap_model!(account_id, entry)
      Ai::GapSettings.update!(account_id, 'model' => entry['model'])
    end

    # The deep model now lives in the deep model-provider role. Drop the old
    # knowledge-gap copy after a save so clearing the role does not resurrect it.
    def clear_legacy_deep_model!(account_id)
      return if Ai::GapSettings.for(account_id)['deepModel'].to_s.blank?

      Ai::GapSettings.update!(account_id, 'deepModel' => '')
    end

    def top_k(raw)
      valid = raw.to_s.match?(/\A\d{1,2}\z/) && raw.to_i.between?(1, MAX_TOP_K)
      raise InvalidError, "topK must be a whole number from 1 to #{MAX_TOP_K}" unless valid

      raw.to_i
    end
  end
end
