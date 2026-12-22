class CreateAiToolsAiPackageRenewals < ActiveRecord::Migration[7.0]
  def change
    create_table :ai_tools_ai_package_renewals do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      t.bigint :actor_id
      t.string :mode, null: false
      t.datetime :period_start
      t.datetime :period_end
      t.integer :ai_used_before, null: false, default: 0
      t.integer :rag_used_before, null: false, default: 0
      t.integer :credits_before, null: false, default: 0
      t.integer :top_up_amount, null: false, default: 0
      t.integer :credits_after, null: false, default: 0
      t.string :source_type
      t.bigint :source_id
      t.jsonb :package_snapshot, null: false, default: {}
      t.datetime :renewed_at, null: false
      t.timestamps
    end

    add_index :ai_tools_ai_package_renewals, %i[account_id period_start], name: 'index_ai_tools_ai_package_renewals_on_account_period'
    add_index :ai_tools_ai_package_renewals, %i[account_id renewed_at], name: 'index_ai_tools_ai_package_renewals_on_account_renewed_at'
  end
end
