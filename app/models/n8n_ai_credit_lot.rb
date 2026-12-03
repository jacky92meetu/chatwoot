class N8nAiCreditLot < ApplicationRecord
  self.table_name = 'n8n_ai_credit_lots'

  belongs_to :account
end
