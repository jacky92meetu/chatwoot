# Latest LLM / embedding prices (USD per 1M tokens) from the public OpenRouter catalog, cached for an hour.
require 'net/http'

module Ai
  class ModelPricing
    CACHE_KEY = 'ai/model_pricing/catalog'.freeze
    ENDPOINTS = %w[https://openrouter.ai/api/v1/models https://openrouter.ai/api/v1/embeddings/models
                   https://openrouter.ai/api/v1/rerank/models].freeze
    ROUTING_SUFFIXES = %w[flex nitro floor].freeze
    ROLES = %w[chat embedding intent gap deep rerank vision media suggest contextual].freeze

    class << self
      # { 'vendor/model' => { 'input' => per 1M, 'output' => per 1M } }; {} when the catalog is unreachable.
      def catalog
        Rails.cache.fetch(CACHE_KEY, expires_in: 1.hour, skip_nil: true) { fetch_catalog.presence }.to_h
      end

      # Drops the cached catalog and fetches the latest prices immediately.
      def refresh!
        Rails.cache.delete(CACHE_KEY)
        fetch_catalog.presence&.tap { |fresh| Rails.cache.write(CACHE_KEY, fresh, expires_in: 1.hour) }.to_h
      end

      # Model ids already cached, never triggers a network call (used for suggestions).
      def cached_ids
        Rails.cache.read(CACHE_KEY).to_h.keys.sort
      end

      def price(model)
        id = normalize(model)
        id.present? ? catalog[id] : nil
      end

      def normalize(model)
        id = model.to_s.strip
        base, suffix = id.split(':', 2)
        ROUTING_SUFFIXES.include?(suffix) ? base : id
      end

      # The model a role uses while no override is set (same source the per-account AI page shows as default).
      def default_model(role)
        engine = AiToolsHubConfig.where(config_type: 'rag_engine', is_active: true).order(:account_id).first
        engine_default = engine&.default_value.to_h
        case role.to_s
        when 'chat', 'gap', 'deep', 'suggest' then engine_default['chatModel'].to_s
        when 'embedding' then engine_default['embeddingModel'].to_s
        when 'contextual' then Ai::ModelProviders::DEFAULT_CONTEXTUAL_MODEL
        when 'rerank' then Ai::SpokeRouting::DEFAULT_RERANK_MODEL
        when 'vision' then Ai::RagImageSettings::DEFAULT_MODEL
        when 'media' then Ai::RagMediaSettings::DEFAULT_MODEL
        else intent_default_model
        end
      end

      # Resolves every role (blank = system default) and returns the prices it found.
      # => { 'chat' => { model:, source: :set|:default, price: {input:, output:} | nil }, ... }
      def resolve(models)
        ROLES.index_with do |role|
          typed = models[role].to_s.strip
          # The deep research model falls back to the knowledge gap model before the system default.
          typed = models['gap'].to_s.strip if role == 'deep' && typed.empty?
          typed = models['chat'].to_s.strip if role == 'suggest' && typed.empty?
          model = typed.presence || default_model(role)
          { model: model, source: typed.present? ? :set : :default, price: price(model) }
        end
      end

      private

      def intent_default_model
        rows = AiToolsHubConfig.where(config_type: 'model', is_active: true).order(:account_id)
        rule = rows.map { |r| (r.value.presence || r.default_value).to_h }.find { |m| m['role'] == 'intent' && m['enabled'] != false }
        Array(rule.to_h['models']).first.to_s
      end

      def fetch_catalog
        ENDPOINTS.each_with_object({}) { |url, all| all.merge!(parse(get(url))) }
      end

      def parse(body)
        Array(JSON.parse(body.to_s)['data']).each_with_object({}) do |m, all|
          pricing = m['pricing'].to_h
          next if m['id'].blank?

          all[m['id']] = { 'input' => per_million(pricing['prompt']), 'output' => per_million(pricing['completion']),
                           'request' => per_token(pricing['request']) }
        end
      rescue JSON::ParserError
        {}
      end

      def per_million(per_token)
        (BigDecimal(per_token.to_s) * 1_000_000).to_f.round(6)
      rescue ArgumentError, TypeError
        0.0
      end

      # Flat price of one call (some rerank models bill per request instead of per token).
      def per_token(value)
        BigDecimal(value.to_s).to_f
      rescue ArgumentError, TypeError
        0.0
      end

      def get(url)
        uri = URI(url)
        Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 4, read_timeout: 8) { |http| http.get(uri.request_uri).body }
      rescue StandardError => e
        Rails.logger.warn("[Ai::ModelPricing] #{url}: #{e.class} #{e.message}")
        '{}'
      end
    end
  end
end
