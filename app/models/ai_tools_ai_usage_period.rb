# == Schema Information
#
# Table name: ai_tools_ai_usage_periods
#
#  id           :bigint           not null, primary key
#  period_end   :datetime         not null
#  period_start :datetime         not null
#  status       :string           default("closed"), not null
#  used         :integer          default(0), not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  account_id   :bigint           not null
#
# Indexes
#
#  index_ai_tools_ai_usage_periods_on_account_period  (account_id,period_start) UNIQUE
#  index_ai_tools_ai_usage_periods_one_active         (account_id) UNIQUE WHERE ((status)::text = 'active'::text)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class AiToolsAiUsagePeriod < ApplicationRecord
  self.table_name = 'ai_tools_ai_usage_periods'

  belongs_to :account

  scope :active_first, -> { order(Arel.sql("CASE WHEN status = 'active' THEN 0 ELSE 1 END"), period_start: :desc, id: :desc) }

  def inclusive_period_end_date
    (period_end - 1.day).to_date
  end

  def period_label
    "#{period_start.to_date} → #{inclusive_period_end_date}"
  end
end
