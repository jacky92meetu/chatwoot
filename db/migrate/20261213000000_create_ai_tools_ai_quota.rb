class CreateAiToolsAiQuota < ActiveRecord::Migration[7.1]
  def change
    create_table :ai_tools_ai_credit_accounts, id: false do |t|
      t.bigint :account_id, null: false, primary_key: true
      t.integer :balance, null: false, default: 0
      t.timestamps
    end
    add_foreign_key :ai_tools_ai_credit_accounts, :accounts, on_delete: :cascade
    add_check_constraint :ai_tools_ai_credit_accounts, 'balance >= 0', name: 'ai_tools_ai_credit_accounts_balance_non_negative'

    create_table :ai_tools_ai_credit_lots do |t|
      t.bigint :account_id, null: false
      t.integer :amount, null: false
      t.integer :remaining, null: false
      t.datetime :expires_at
      t.bigint :source_transaction_id
      t.timestamps
    end
    add_index :ai_tools_ai_credit_lots, %i[account_id expires_at], where: 'remaining > 0',
                                                              name: 'index_ai_tools_ai_credit_lots_on_account_expiry'
    add_foreign_key :ai_tools_ai_credit_lots, :accounts, on_delete: :cascade
    add_check_constraint :ai_tools_ai_credit_lots, 'remaining >= 0', name: 'ai_tools_ai_credit_lots_remaining_non_negative'

    create_table :ai_tools_ai_credit_transactions do |t|
      t.bigint :account_id, null: false
      t.integer :delta, null: false
      t.integer :balance_after, null: false
      t.string :reason, null: false
      t.bigint :lot_id
      t.string :reference_type
      t.bigint :reference_id
      t.bigint :actor_id
      t.text :note
      t.timestamps
    end
    add_index :ai_tools_ai_credit_transactions, %i[account_id created_at],
              name: 'index_ai_tools_ai_credit_transactions_on_account_created'
    add_index :ai_tools_ai_credit_transactions, %i[account_id reference_type reference_id], unique: true,
                                                                                       where: 'reference_id IS NOT NULL',
                                                                                       name: 'index_ai_tools_ai_credit_transactions_on_reference'
    add_foreign_key :ai_tools_ai_credit_transactions, :accounts, on_delete: :cascade

    create_table :ai_tools_ai_usage_periods do |t|
      t.bigint :account_id, null: false
      t.datetime :period_start, null: false
      t.datetime :period_end, null: false
      t.integer :used, null: false, default: 0
      t.timestamps
    end
    add_index :ai_tools_ai_usage_periods, %i[account_id period_start], unique: true,
                                                                  name: 'index_ai_tools_ai_usage_periods_on_account_period'
    add_foreign_key :ai_tools_ai_usage_periods, :accounts, on_delete: :cascade
  end
end
