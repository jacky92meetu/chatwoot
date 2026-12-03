class N8nAiCreditAccount < ApplicationRecord
  self.table_name = 'n8n_ai_credit_accounts'
  self.primary_key = 'account_id'

  belongs_to :account
end
