class AllowNegativeAiCreditBalance < ActiveRecord::Migration[7.1]
  def change
    remove_check_constraint :ai_tools_ai_credit_accounts,
                            'balance >= 0',
                            name: 'ai_tools_ai_credit_accounts_balance_non_negative'

    add_column :ai_tools_ai_credit_transactions, :target_balance, :integer
  end
end
