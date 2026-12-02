class DropSingleGlobalRagRunIndex < ActiveRecord::Migration[7.1]
  INDEX_NAME = 'n8n_rag_index_runs_one_running_global_idx'.freeze

  def up
    return unless table_exists?(:n8n_rag_index_runs)

    remove_index :n8n_rag_index_runs, name: INDEX_NAME if index_name_exists?(:n8n_rag_index_runs, INDEX_NAME)
  end

  def down
    # The global lock was intentionally removed; per-account uniqueness remains
    # enforced by n8n_rag_index_runs_one_running_idx.
  end
end
