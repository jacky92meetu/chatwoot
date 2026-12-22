class CreateAiToolsRagReindexUsages < ActiveRecord::Migration[7.1]
  def change
    create_table :ai_tools_rag_reindex_usages do |t|
      t.bigint :account_id, null: false
      t.uuid :hub_config_id, null: false
      t.text :source_key, null: false
      t.bigint :run_id, null: false
      t.string :mode, null: false
      t.integer :credits_charged, null: false, default: 0
      t.datetime :period_start
      t.timestamps
    end

    add_index :ai_tools_rag_reindex_usages, %i[account_id hub_config_id run_id],
              unique: true, name: 'index_ai_tools_rag_reindex_usages_on_run_source'
    add_index :ai_tools_rag_reindex_usages, %i[account_id period_start],
              name: 'index_ai_tools_rag_reindex_usages_on_account_period'
    add_foreign_key :ai_tools_rag_reindex_usages, :accounts, on_delete: :cascade
    add_foreign_key :ai_tools_rag_reindex_usages, :ai_tools_hub_configs, column: :hub_config_id, on_delete: :cascade
    add_foreign_key :ai_tools_rag_reindex_usages, :ai_tools_rag_index_runs, column: :run_id, on_delete: :cascade
  end
end
