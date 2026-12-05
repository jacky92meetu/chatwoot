class AddOriginToN8nAiUnansweredQueries < ActiveRecord::Migration[7.1]
  def change
    add_column :n8n_ai_unanswered_queries, :origin, :string, default: 'conversation', null: false
    add_index :n8n_ai_unanswered_queries, [:account_id, :origin], name: 'index_n8n_ai_unanswered_on_account_origin'
  end
end
