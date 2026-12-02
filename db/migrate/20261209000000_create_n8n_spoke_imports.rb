class CreateN8nSpokeImports < ActiveRecord::Migration[7.1]
  def change
    create_table :n8n_spoke_imports, id: :uuid do |t|
      t.bigint :account_id, null: false
      t.string :name, null: false
      t.text :url, null: false
      t.string :spec_type, null: false, default: 'openapi'
      t.datetime :last_synced_at
      t.text :last_error
      t.boolean :is_active, null: false, default: true
      t.timestamps
    end

    add_index :n8n_spoke_imports, :account_id
    add_index :n8n_spoke_imports, %i[account_id name], unique: true
    add_foreign_key :n8n_spoke_imports, :accounts, column: :account_id, on_delete: :cascade

    add_column :n8n_spoke_configs, :import_id, :uuid
    add_column :n8n_spoke_configs, :source, :string, null: false, default: 'manual'
    add_index :n8n_spoke_configs, :import_id
    add_index :n8n_spoke_configs, :source
    add_foreign_key :n8n_spoke_configs, :n8n_spoke_imports, column: :import_id, on_delete: :cascade
  end
end
