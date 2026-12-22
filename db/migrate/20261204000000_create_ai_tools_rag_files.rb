class CreateAiToolsRagFiles < ActiveRecord::Migration[7.1]
  # Uploaded text documents for RAG sources. Content lives outside the hub
  # config JSON so listing sources never loads the full document text.
  def change
    create_table :ai_tools_rag_files do |t|
      t.references :hub_config, type: :uuid, null: false, index: { unique: true },
                                foreign_key: { to_table: :ai_tools_hub_configs, on_delete: :cascade }
      t.references :account, null: false, index: true,
                             foreign_key: { on_delete: :cascade }
      t.string :filename, null: false
      t.string :content_type
      t.integer :byte_size, null: false, default: 0
      t.text :content, null: false
      t.timestamps
    end
  end
end
