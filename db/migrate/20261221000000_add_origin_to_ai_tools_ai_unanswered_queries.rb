class AddOriginToAiToolsAiUnansweredQueries < ActiveRecord::Migration[7.1]
  def change
    add_column :ai_tools_ai_unanswered_queries, :origin, :string, default: 'conversation', null: false
    add_index :ai_tools_ai_unanswered_queries, [:account_id, :origin], name: 'index_ai_tools_ai_unanswered_on_account_origin'
  end
end
