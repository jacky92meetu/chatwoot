class AddFixAnalysisCountToN8nAiUnansweredQueries < ActiveRecord::Migration[7.1]
  def change
    add_column :n8n_ai_unanswered_queries, :fix_analysis_count, :integer, default: 0, null: false
  end
end
