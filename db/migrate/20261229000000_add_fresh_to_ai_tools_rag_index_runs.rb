class AddFreshToAiToolsRagIndexRuns < ActiveRecord::Migration[7.1]
  def change
    add_column :ai_tools_rag_index_runs, :fresh, :boolean, null: false, default: false
  end
end
