class N8nAiCreditTransaction < ApplicationRecord
  self.table_name = 'n8n_ai_credit_transactions'

  belongs_to :account
end
