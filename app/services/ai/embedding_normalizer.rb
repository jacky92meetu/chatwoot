class Ai::EmbeddingNormalizer
  # Normalizes provider embeddings to the fixed pgvector dimension used by the
  # RAG tables. Lower-dimensional models are zero-padded, which preserves cosine
  # distance while letting accounts use different embedding models.
  MAX_DIMENSIONS = 4096

  def self.normalize(vector, dimensions: MAX_DIMENSIONS)
    raise ArgumentError, 'Embedding must be a non-empty array' unless vector.is_a?(Array) && vector.any?

    target_dimensions = dimensions.to_i
    raise ArgumentError, "Embedding dimension must be from 1 to #{MAX_DIMENSIONS}" unless target_dimensions.between?(1, MAX_DIMENSIONS)

    returned_dimensions = vector.length
    if returned_dimensions > MAX_DIMENSIONS
      raise ArgumentError,
            "Embedding model returned #{returned_dimensions} dimensions; this installation supports up to #{MAX_DIMENSIONS}."
    end

    return vector if returned_dimensions == target_dimensions
    if target_dimensions != MAX_DIMENSIONS
      raise ArgumentError, "Embedding model returned #{returned_dimensions} dimensions; expected exactly #{target_dimensions}."
    end

    vector + Array.new(target_dimensions - returned_dimensions, 0)
  end
end
