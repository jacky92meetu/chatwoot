class AddAiFixToAiToolsAiUnansweredQueries < ActiveRecord::Migration[7.2]
  def change
    change_table :ai_tools_ai_unanswered_queries, bulk: true do |t|
      t.string :fix_status
      t.boolean :fix_auto, null: false, default: false
      t.datetime :fix_queued_at
      t.jsonb :ai_analysis, null: false, default: {}
      t.datetime :analysed_at
      t.decimal :analysis_cost_usd, precision: 12, scale: 8
      t.datetime :fix_approved_at
      t.bigint :fix_approved_by_id
      t.integer :fix_credits_charged, null: false, default: 0
    end

    add_index :ai_tools_ai_unanswered_queries, [:account_id, :fix_status],
              name: 'index_ai_tools_ai_unanswered_on_account_fix_status'
  end
end
