class AddEmbeddingMigrationDigestToRagRuns < ActiveRecord::Migration[7.2]
  def change
    add_column :ai_tools_rag_index_runs, :embedding_migration_digest, :string
  end
end
