class CreateAiToolsRagSources < ActiveRecord::Migration[7.1]
  DEPENDENT_TABLES = %i[ai_tools_rag_files ai_tools_rag_reindex_pages ai_tools_rag_reindex_usages].freeze

  # RAG sources used to be `rag_site` rows in ai_tools_hub_configs. Rows keep their ids so the
  # hub_config_id columns that point at them stay valid once the foreign keys are repointed.
  def up
    create_table :ai_tools_rag_sources, id: :uuid, default: -> { 'gen_random_uuid()' } do |t|
      t.references :account, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.string :name, limit: 100, null: false
      t.jsonb :value
      t.jsonb :default_value, null: false
      t.text :description
      t.boolean :is_active, null: false, default: true
      t.timestamps
      t.index %i[account_id name], unique: true, name: 'index_ai_tools_rag_sources_on_account_id_and_name'
      t.check_constraint "btrim(name::text) <> ''", name: 'rag_sources_name_not_blank'
      t.check_constraint "jsonb_typeof(default_value) = 'object'", name: 'rag_sources_default_value_is_object'
      t.check_constraint "value IS NULL OR jsonb_typeof(value) = 'object'", name: 'rag_sources_value_is_object'
    end

    execute <<~SQL.squish
      INSERT INTO ai_tools_rag_sources (id, account_id, name, value, default_value, description, is_active, created_at, updated_at)
      SELECT id, account_id, name, value, default_value, description, is_active, created_at, updated_at
      FROM ai_tools_hub_configs WHERE config_type = 'rag_site'
    SQL

    DEPENDENT_TABLES.each do |table|
      remove_foreign_key table, column: :hub_config_id
      add_foreign_key table, :ai_tools_rag_sources, column: :hub_config_id, on_delete: :cascade
    end

    execute "DELETE FROM ai_tools_hub_configs WHERE config_type = 'rag_site'"
  end

  def down
    execute <<~SQL.squish
      INSERT INTO ai_tools_hub_configs (id, account_id, config_type, name, value, default_value, description, is_active, created_at, updated_at)
      SELECT id, account_id, 'rag_site', name, value, default_value, description, is_active, created_at, updated_at
      FROM ai_tools_rag_sources
    SQL

    DEPENDENT_TABLES.each do |table|
      remove_foreign_key table, column: :hub_config_id
      add_foreign_key table, :ai_tools_hub_configs, column: :hub_config_id, on_delete: :cascade
    end

    drop_table :ai_tools_rag_sources
  end
end
