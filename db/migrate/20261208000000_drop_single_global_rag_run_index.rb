class DropSingleGlobalRagRunIndex < ActiveRecord::Migration[7.1]
  INDEX_NAME = 'ai_tools_rag_index_runs_one_running_global_idx'.freeze

  def up
    return unless table_exists?(:ai_tools_rag_index_runs)

    remove_index :ai_tools_rag_index_runs, name: INDEX_NAME if index_name_exists?(:ai_tools_rag_index_runs, INDEX_NAME)
  end

  def down
    # The global lock was intentionally removed; per-account uniqueness remains
    # enforced by ai_tools_rag_index_runs_one_running_idx.
  end
end
