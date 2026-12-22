# == Schema Information
#
# Table name: ai_tools_ai_usage_periods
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
#  index_ai_tools_ai_usage_periods_on_account_period  (account_id,period_start) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class AiToolsAiUsagePeriod < ApplicationRecord
  self.table_name = 'ai_tools_ai_usage_periods'

  belongs_to :account
end
