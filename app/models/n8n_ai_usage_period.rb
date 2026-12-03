class N8nAiUsagePeriod < ApplicationRecord
  self.table_name = 'n8n_ai_usage_periods'

  belongs_to :account
end
