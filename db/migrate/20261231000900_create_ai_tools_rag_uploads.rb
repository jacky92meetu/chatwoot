class CreateAiToolsRagUploads < ActiveRecord::Migration[7.2]
  def change
    create_table :ai_tools_rag_uploads do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      t.uuid :source_id, null: false
      t.string :filename, null: false
      t.string :content_type
      t.integer :byte_size, null: false, default: 0
      t.binary :raw_content
      t.string :status, null: false, default: 'queued'
      t.string :stage
      t.integer :progress, null: false, default: 0
      t.integer :total, null: false, default: 1
      t.integer :pages, null: false, default: 0
      t.integer :chunks, null: false, default: 0
      t.text :error
      t.timestamptz :started_at
      t.timestamptz :finished_at
      t.timestamps
    end

    add_index :ai_tools_rag_uploads, :source_id
    add_foreign_key :ai_tools_rag_uploads, :ai_tools_rag_sources, column: :source_id, on_delete: :cascade
    add_index :ai_tools_rag_uploads, %i[account_id created_at]
  end
end
