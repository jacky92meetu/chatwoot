class CreateAiToolsAiPlaygroundRuns < ActiveRecord::Migration[7.1]
  def change
    create_table :ai_tools_ai_playground_runs do |t|
      t.bigint :account_id, null: false
      t.decimal :cost_usd, precision: 12, scale: 8, null: false, default: 0
      t.integer :llm_calls, null: false, default: 0
      t.datetime :created_at, null: false
    end
    add_index :ai_tools_ai_playground_runs, %i[account_id created_at], name: 'index_ai_tools_ai_playground_runs_on_account_created'
    add_column :ai_tools_ai_llm_usages, :source, :string
  end
end
