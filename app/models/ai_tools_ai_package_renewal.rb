# == Schema Information
#
# Table name: ai_tools_ai_package_renewals
#
#  id               :bigint           not null, primary key
#  ai_used_before   :integer          default(0), not null
#  credits_after    :integer          default(0), not null
#  credits_before   :integer          default(0), not null
#  mode             :string           not null
#  package_snapshot :jsonb            not null
#  period_end       :datetime
#  period_start     :datetime
#  rag_used_before  :integer          default(0), not null
#  reason           :string           default("renewal"), not null
#  renewed_at       :datetime         not null
#  source_type      :string
#  top_up_amount    :integer          default(0), not null
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#  account_id       :bigint           not null
#  actor_id         :bigint
#  cycle_id         :bigint
#  source_id        :bigint
#
# Indexes
#
#  index_ai_tools_ai_package_renewals_on_account_id          (account_id)
#  index_ai_tools_ai_package_renewals_on_account_period      (account_id,period_start)
#  index_ai_tools_ai_package_renewals_on_account_renewed_at  (account_id,renewed_at)
#  index_ai_tools_ai_package_renewals_on_cycle_id            (cycle_id)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (cycle_id => ai_tools_ai_usage_periods.id) ON DELETE => nullify
#
class AiToolsAiPackageRenewal < ApplicationRecord
  self.table_name = 'ai_tools_ai_package_renewals'

  belongs_to :account

  validates :mode, presence: true
  validates :renewed_at, presence: true

  scope :latest_first, -> { order(renewed_at: :desc, id: :desc) }

  def self.latest_for(account_id, period_start: nil)
    scope = where(account_id: account_id)
    scope = scope.where(period_start: period_start) if period_start
    scope.latest_first.first
  end
end
