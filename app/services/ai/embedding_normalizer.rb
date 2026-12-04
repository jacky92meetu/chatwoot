class Ai::EmbeddingNormalizer
  # Normalizes provider embeddings to the fixed pgvector dimension used by the
  # RAG tables. Lower-dimensional models are zero-padded, which preserves cosine
  # distance while letting accounts use different embedding models.
  MAX_DIMENSIONS = 4096

  def self.normalize(vector)
    raise ArgumentError, 'Embedding must be a non-empty array' unless vector.is_a?(Array) && vector.any?

    dimensions = vector.length
    if dimensions > MAX_DIMENSIONS
      raise ArgumentError,
            "Embedding model returned #{dimensions} dimensions; this installation supports up to #{MAX_DIMENSIONS}."
    end

    return vector if dimensions == MAX_DIMENSIONS

    vector + Array.new(MAX_DIMENSIONS - dimensions, 0)
  end
end
