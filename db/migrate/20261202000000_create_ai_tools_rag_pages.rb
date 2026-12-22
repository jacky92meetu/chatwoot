class CreateAiToolsRagPages < ActiveRecord::Migration[7.1]
  # Page ledger for incremental RAG re-indexing: stores a hash of each page's
  # extracted text so unchanged pages can reuse their existing embeddings.
  def change
    create_table :ai_tools_rag_pages do |t|
      t.bigint :account_id, null: false
      t.text :url, null: false
      t.text :site
      t.text :content_hash, null: false
      t.integer :chunk_count, null: false, default: 0
      t.datetime :updated_at, null: false, default: -> { 'CURRENT_TIMESTAMP' }
    end

    add_index :ai_tools_rag_pages, %i[account_id url], unique: true
    add_index :ai_tools_rag_pages, :account_id
    add_foreign_key :ai_tools_rag_pages, :accounts, column: :account_id, on_delete: :cascade
  end
end
