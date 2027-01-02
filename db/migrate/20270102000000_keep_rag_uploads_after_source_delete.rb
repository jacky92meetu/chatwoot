# Upload rows count toward the daily re-index limit, so deleting a source must not remove them.
class KeepRagUploadsAfterSourceDelete < ActiveRecord::Migration[7.2]
  def up
    change_column_null :ai_tools_rag_uploads, :source_id, true
    remove_foreign_key :ai_tools_rag_uploads, column: :source_id
    add_foreign_key :ai_tools_rag_uploads, :ai_tools_rag_sources, column: :source_id, on_delete: :nullify
  end

  def down
    execute 'DELETE FROM ai_tools_rag_uploads WHERE source_id IS NULL'
    remove_foreign_key :ai_tools_rag_uploads, column: :source_id
    add_foreign_key :ai_tools_rag_uploads, :ai_tools_rag_sources, column: :source_id, on_delete: :cascade
    change_column_null :ai_tools_rag_uploads, :source_id, false
  end
end
