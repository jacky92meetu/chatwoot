class AddAccuracyPlusRagSupport < ActiveRecord::Migration[7.2]
  disable_ddl_transaction!

  def up
    add_column :ai_tools_docs, :embedding_1024, :vector, limit: 1024
    add_column :ai_tools_qa_cache, :embedding_1024, :vector, limit: 1024

    create_table :ai_tools_rag_embedding_states do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }, index: { unique: true }
      t.string :status, null: false, default: 'legacy'
      t.string :embedding_model
      t.integer :dimensions, null: false, default: 4096
      t.datetime :migrated_at
      t.timestamps
    end

    create_table :ai_tools_rag_eval_cases do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }, index: true
      t.string :name, null: false
      t.text :question, null: false
      t.text :expected_source, null: false
      t.text :expected_answer, null: false
      t.boolean :is_active, null: false, default: true
      t.timestamps
    end
    add_index :ai_tools_rag_eval_cases, %i[account_id name], unique: true

    create_table :ai_tools_rag_eval_runs do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }, index: true
      t.string :package_slug
      t.string :status, null: false, default: 'running'
      t.jsonb :metrics, null: false, default: {}
      t.jsonb :results, null: false, default: []
      t.datetime :started_at, null: false
      t.datetime :finished_at
      t.timestamps
    end

    execute <<~SQL
      CREATE INDEX CONCURRENTLY ai_tools_docs_embedding_1024_hnsw_idx
      ON ai_tools_docs USING hnsw (embedding_1024 vector_cosine_ops)
      WHERE embedding_1024 IS NOT NULL
    SQL
    execute <<~SQL
      CREATE INDEX CONCURRENTLY ai_tools_qa_cache_embedding_1024_hnsw_idx
      ON ai_tools_qa_cache USING hnsw (embedding_1024 vector_cosine_ops)
      WHERE embedding_1024 IS NOT NULL
    SQL
    execute <<~SQL
      CREATE INDEX CONCURRENTLY ai_tools_docs_content_fts_idx
      ON ai_tools_docs USING gin (to_tsvector('simple', coalesce("pageContent", '')))
    SQL
  end

  def down
    execute 'DROP INDEX CONCURRENTLY IF EXISTS ai_tools_docs_content_fts_idx'
    execute 'DROP INDEX CONCURRENTLY IF EXISTS ai_tools_qa_cache_embedding_1024_hnsw_idx'
    execute 'DROP INDEX CONCURRENTLY IF EXISTS ai_tools_docs_embedding_1024_hnsw_idx'
    drop_table :ai_tools_rag_eval_runs
    drop_table :ai_tools_rag_eval_cases
    drop_table :ai_tools_rag_embedding_states
    remove_column :ai_tools_qa_cache, :embedding_1024
    remove_column :ai_tools_docs, :embedding_1024
  end
end
