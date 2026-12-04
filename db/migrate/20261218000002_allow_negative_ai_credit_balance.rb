class AllowNegativeAiCreditBalance < ActiveRecord::Migration[7.1]
  def change
    remove_check_constraint :n8n_ai_credit_accounts,
                            'balance >= 0',
                            name: 'n8n_ai_credit_accounts_balance_non_negative'

    add_column :n8n_ai_credit_transactions, :target_balance, :integer
  end
end
