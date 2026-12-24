# Idempotency ledger for cycle-mode credit charges (especially replies keyed by source message).
# == Schema Information
#
# Table name: ai_tools_ai_usage_charges
#
#  id             :bigint           not null, primary key
#  credits        :integer          default(0), not null
#  reason         :string           not null
#  reference_type :string
#  created_at     :datetime         not null
#  account_id     :bigint           not null
#  cycle_id       :bigint
#  reference_id   :bigint
#
# Indexes
#
#  index_ai_tools_ai_usage_charges_on_account_created  (account_id,created_at)
#  index_ai_tools_ai_usage_charges_on_cycle_id         (cycle_id)
#  index_ai_tools_ai_usage_charges_on_reference        (account_id,reference_type,reference_id) UNIQUE WHERE (reference_id IS NOT NULL)
#
# Foreign Keys
#
#  fk_rails_...  (cycle_id => ai_tools_ai_usage_periods.id) ON DELETE => nullify
#
class AiToolsAiUsageCharge < ApplicationRecord
  self.table_name = 'ai_tools_ai_usage_charges'
end
