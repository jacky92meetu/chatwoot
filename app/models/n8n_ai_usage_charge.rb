# Idempotency ledger for cycle-mode credit charges (especially replies keyed by source message).
# == Schema Information
#
# Table name: n8n_ai_usage_charges
#
#  id             :bigint           not null, primary key
#  credits        :integer          default(0), not null
#  reason         :string           not null
#  reference_type :string
#  created_at     :datetime         not null
#  account_id     :bigint           not null
#  reference_id   :bigint
#
# Indexes
#
#  index_n8n_ai_usage_charges_on_account_created  (account_id,created_at)
#  index_n8n_ai_usage_charges_on_reference        (account_id,reference_type,reference_id) UNIQUE WHERE (reference_id IS NOT NULL)
#
class N8nAiUsageCharge < ApplicationRecord
  self.table_name = 'n8n_ai_usage_charges'
end
