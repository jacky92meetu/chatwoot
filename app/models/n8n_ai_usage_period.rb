# == Schema Information
#
# Table name: n8n_ai_usage_periods
#
#  id           :bigint           not null, primary key
#  period_end   :datetime         not null
#  period_start :datetime         not null
#  used         :integer          default(0), not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  account_id   :bigint           not null
#
# Indexes
#
#  index_n8n_ai_usage_periods_on_account_period  (account_id,period_start) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class N8nAiUsagePeriod < ApplicationRecord
  self.table_name = 'n8n_ai_usage_periods'

  belongs_to :account
end
