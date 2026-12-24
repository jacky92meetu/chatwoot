# Keeps one embedding per API spoke (its name, AI intent and description) so a customer message can be compared
# with every spoke without sending them all to an LLM. A vector is current while its model, dimensions, and text match.
class Ai::SpokeEmbedder
  BATCH = 50

  class << self
    def text_for(row)
      row = (row.respond_to?(:attributes) ? row.attributes : row.to_h).stringify_keys
      [row['name'].to_s.tr('_', ' '), row['ai_intent_instruction'].to_s, row['description'].to_s]
        .map(&:strip).compact_blank.uniq.join('. ').first(1_000)
    end

    def digest_for(model, row, dimensions: nil)
      signature = [model, dimensions, text_for(row)].compact.join("\n")
      Digest::SHA256.hexdigest(signature)
    end

    # Embeds every active spoke of the account whose vector is missing or outdated.
    def call(account_id, cfg: nil)
      cfg ||= Ai::HubConfig.load(account_id)
      model = cfg[:ai_tools_rag].to_h['embeddingModel'].to_s
      return 0 if model.blank?
      return 0 unless AiTools::AiQuota.available?(account_id)

      dimensions = Ai::RagEmbeddingIndex.request_dimensions(cfg[:ai_tools_rag])
      stale = AiToolsSpokeConfig.where(account_id: account_id).active.to_a.reject do |spoke|
        spoke.intent_embedding_digest == digest_for(model, spoke, dimensions: dimensions)
      end
      client = Ai::LlmClients.for(cfg, 'embedding', account_id: account_id)
      stale.each_slice(BATCH) { |batch| embed_batch(client, model, batch, dimensions) }
      stale.size
    end

    private

    def embed_batch(client, model, spokes, dimensions)
      options = dimensions ? { dimensions: dimensions } : {}
      response = client.embeddings(model, spokes.map { |s| text_for(s) }, **options)
      Array(response['data']).sort_by { |d| d['index'].to_i }.each_with_index do |item, i|
        digest = digest_for(model, spokes[i], dimensions: dimensions)
        store(spokes[i], digest, Ai::EmbeddingNormalizer.normalize(item['embedding']))
      end
    end

    def store(spoke, digest, vector)
      sql = AiToolsSpokeConfig.sanitize_sql_array(
        ['UPDATE ai_tools_spoke_configs SET intent_embedding = ?::vector, intent_embedding_digest = ? WHERE id = ?',
         "[#{vector.join(',')}]", digest, spoke.id]
      )
      AiToolsSpokeConfig.connection.execute(sql)
    end
  end
end
