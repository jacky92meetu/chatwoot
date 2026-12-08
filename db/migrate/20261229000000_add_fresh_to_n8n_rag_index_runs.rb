class AddFreshToN8nRagIndexRuns < ActiveRecord::Migration[7.1]
  def change
    add_column :n8n_rag_index_runs, :fresh, :boolean, null: false, default: false
  end
end
