class CreateAiToolsRagEmbeddingMetering < ActiveRecord::Migration[7.1]
  def change
    create_table :ai_tools_rag_embedding_buckets do |t|
      t.bigint :account_id, null: false
      t.string :bucket_key, null: false
      t.datetime :period_start
      t.bigint :tokens_used, null: false, default: 0
      t.integer :credits_charged, null: false, default: 0
      t.timestamps
    end
    add_index :ai_tools_rag_embedding_buckets, %i[account_id bucket_key], unique: true,
                                                                     name: 'index_ai_tools_rag_embedding_buckets_on_account_key'
    add_foreign_key :ai_tools_rag_embedding_buckets, :accounts, on_delete: :cascade

    create_table :ai_tools_rag_embedding_charges do |t|
      t.bigint :account_id, null: false
      t.bigint :bucket_id, null: false
      t.integer :block_number, null: false
      t.integer :credits, null: false, default: 0
      t.timestamps
    end
    add_index :ai_tools_rag_embedding_charges, %i[bucket_id block_number], unique: true,
                                                                      name: 'index_ai_tools_rag_embedding_charges_on_bucket_block'
    add_foreign_key :ai_tools_rag_embedding_charges, :ai_tools_rag_embedding_buckets, column: :bucket_id, on_delete: :cascade
    add_foreign_key :ai_tools_rag_embedding_charges, :accounts, on_delete: :cascade

    create_table :ai_tools_rag_reindex_pages do |t|
      t.bigint :account_id, null: false
      t.bigint :run_id, null: false
      t.uuid :hub_config_id, null: false
      t.text :url, null: false
      t.text :site
      t.string :status, null: false, default: 'pending'
      t.text :content_hash
      t.integer :chunk_count, null: false, default: 0
      t.integer :chunks_embedded, null: false, default: 0
      t.bigint :input_tokens, null: false, default: 0
      t.integer :credits_charged, null: false, default: 0
      t.jsonb :payload, null: false, default: {}
      t.timestamps
    end
    add_index :ai_tools_rag_reindex_pages, %i[run_id url], unique: true,
                                                      name: 'index_ai_tools_rag_reindex_pages_on_run_url'
    add_index :ai_tools_rag_reindex_pages, %i[account_id status],
              name: 'index_ai_tools_rag_reindex_pages_on_account_status'
    add_foreign_key :ai_tools_rag_reindex_pages, :accounts, on_delete: :cascade
    add_foreign_key :ai_tools_rag_reindex_pages, :ai_tools_rag_index_runs, column: :run_id, on_delete: :cascade
    add_foreign_key :ai_tools_rag_reindex_pages, :ai_tools_hub_configs, column: :hub_config_id, on_delete: :cascade

    change_column_null :ai_tools_rag_reindex_usages, :run_id, true
    add_column :ai_tools_rag_reindex_usages, :source_type, :string, null: false, default: 'reindex'
    add_column :ai_tools_rag_reindex_usages, :input_tokens, :bigint, null: false, default: 0
    add_column :ai_tools_rag_reindex_usages, :embedding_calls, :integer, null: false, default: 0
    add_column :ai_tools_rag_reindex_usages, :provider_cost_usd, :decimal, precision: 12, scale: 8, null: false, default: 0
    add_index :ai_tools_rag_reindex_usages, %i[account_id created_at],
              name: 'index_ai_tools_rag_reindex_usages_on_account_created'

    add_column :ai_tools_rag_index_runs, :embedding_tokens, :bigint, null: false, default: 0
    add_column :ai_tools_rag_index_runs, :embedding_credits_charged, :integer, null: false, default: 0
    add_column :ai_tools_rag_index_runs, :pending_pages, :integer, null: false, default: 0
    add_column :ai_tools_rag_index_runs, :pending_chunks, :integer, null: false, default: 0
    add_column :ai_tools_rag_index_runs, :paused_at, :timestamptz
    add_column :ai_tools_rag_index_runs, :pause_reason, :text
    add_column :ai_tools_rag_index_runs, :removed_urls, :jsonb, null: false, default: []
    add_column :ai_tools_rag_index_runs, :crawl_summary, :jsonb, null: false, default: []

    remove_check_constraint :ai_tools_rag_index_runs,
                            "status = ANY (ARRAY['running'::text, 'success'::text, 'failed'::text])",
                            name: 'ai_tools_rag_index_runs_status_check'
    add_check_constraint :ai_tools_rag_index_runs,
                         "status = ANY (ARRAY['running'::text, 'paused'::text, 'success'::text, 'failed'::text])",
                         name: 'ai_tools_rag_index_runs_status_check'
    add_index :ai_tools_rag_index_runs, :account_id, unique: true, where: "status = 'paused'::text",
                                                name: 'ai_tools_rag_index_runs_one_paused_idx'
  end
end
