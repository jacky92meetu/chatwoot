class ExpandAiToolsEmbeddingDimensions < ActiveRecord::Migration[7.1]
  OLD_DIMENSIONS = 1536
  NEW_DIMENSIONS = 4096

  def up
    pad = Array.new(NEW_DIMENSIONS - OLD_DIMENSIONS, '0').join(',')
    expand_embedding_column(:ai_tools_docs, pad, null: true)
    expand_embedding_column(:ai_tools_qa_cache, pad, null: false)
  end

  def down
    raise ActiveRecord::IrreversibleMigration, 'Embedding dimensions cannot be safely reduced after indexing.'
  end

  private

  def expand_embedding_column(table, pad, null:)
    add_column table, :embedding_4096, :vector, limit: NEW_DIMENSIONS, null: null
    execute <<~SQL.squish
      UPDATE #{table}
      SET embedding_4096 = (rtrim(embedding::text, ']') || ',#{pad}]')::vector
      WHERE embedding IS NOT NULL
    SQL
    remove_column table, :embedding
    rename_column table, :embedding_4096, :embedding
    # pgvector HNSW indexes are limited to 2000 dimensions, so 4096-dimension
    # vectors cannot be indexed here. The query still performs exact cosine
    # search; add a per-dimension index strategy later if scale requires it.
  end
end
