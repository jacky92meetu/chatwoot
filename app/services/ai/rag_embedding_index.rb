require 'digest'

class Ai::RagEmbeddingIndex
  TARGET_DIMENSIONS = 1024
  LEGACY_COLUMN = 'embedding'.freeze
  TARGET_COLUMN = 'embedding_1024'.freeze

  class << self
    def migrated?(account_id, rag_settings: nil, model_providers: nil)
      state = AiToolsRagEmbeddingState.find_by(account_id: account_id, status: 'migrated', dimensions: TARGET_DIMENSIONS)
      return false unless state && request_dimensions(rag_settings) == TARGET_DIMENSIONS

      state.embedding_model == rag_settings.to_h['embeddingModel'].to_s &&
        state.embedding_provider_digest == provider_digest(model_providers)
    end

    def vector_search_compatible?(account_id, rag_settings: nil, model_providers: nil)
      request_dimensions(rag_settings) != TARGET_DIMENSIONS ||
        migrated?(account_id, rag_settings: rag_settings, model_providers: model_providers)
    end

    def column_for(account_id, rag_settings: nil, model_providers: nil)
      migrated?(account_id, rag_settings: rag_settings, model_providers: model_providers) ? TARGET_COLUMN : LEGACY_COLUMN
    end

    def request_dimensions(rag_settings)
      dimensions = rag_settings.to_h['embeddingDimensions'].to_i
      dimensions == TARGET_DIMENSIONS ? TARGET_DIMENSIONS : nil
    end

    def normalize_for_config(vector, rag_settings)
      dimensions = request_dimensions(rag_settings)
      dimensions ? Ai::EmbeddingNormalizer.normalize(vector, dimensions: dimensions) : Ai::EmbeddingNormalizer.normalize(vector)
    end

    def query_vector(account_id, vector, rag_settings: nil, model_providers: nil)
      dimensions = if migrated?(account_id, rag_settings: rag_settings, model_providers: model_providers)
                     TARGET_DIMENSIONS
                   else
                     Ai::EmbeddingNormalizer::MAX_DIMENSIONS
                   end
      Ai::EmbeddingNormalizer.normalize(vector, dimensions: dimensions)
    end

    def provider_digest(model_providers)
      settings = model_providers.to_h.stringify_keys['embedding'].to_h.stringify_keys.slice('provider', 'base_url')
      Digest::SHA256.hexdigest(settings.to_json)
    end

    def migration_digest(rag_settings, model_providers)
      settings = rag_settings.to_h
      Digest::SHA256.hexdigest(
        [settings['embeddingModel'], request_dimensions(settings), provider_digest(model_providers)].join("\u0000")
      )
    end

    def mark_migrated!(account_id, model, model_providers: nil)
      missing = ActiveRecord::Base.connection.select_value(
        ActiveRecord::Base.sanitize_sql_array(
          ['SELECT count(*) FROM ai_tools_docs WHERE account_id = ? AND embedding_1024 IS NULL', account_id]
        )
      ).to_i
      raise "Cannot cut over account #{account_id}: #{missing} indexed chunks have no 1024-dimensional embedding" if missing.positive?

      AiToolsRagEmbeddingState.find_or_initialize_by(account_id: account_id).update!(
        status: 'migrated', embedding_model: model, dimensions: TARGET_DIMENSIONS,
        embedding_provider_digest: provider_digest(model_providers), migrated_at: Time.current
      )
    end
  end
end
