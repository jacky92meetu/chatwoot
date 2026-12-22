# One successful per-click or per-approval AI credit charge. Kept in both quota modes so
# usage reports can break credits down by action even when cycle mode has no credit ledger.
# == Schema Information
#
# Table name: ai_tools_ai_action_charges
#
#  id             :bigint           not null, primary key
#  action         :string           not null
#  credits        :integer          default(0), not null
#  mode           :string           default("cycle"), not null
#  reference_type :string
#  created_at     :datetime         not null
#  account_id     :bigint           not null
#  reference_id   :bigint
#
# Indexes
#
#  index_ai_tools_ai_action_charges_on_account_action_created  (account_id,action,created_at)
#  index_ai_tools_ai_action_charges_on_account_created         (account_id,created_at)
#
class AiToolsAiActionCharge < ApplicationRecord
  self.table_name = 'ai_tools_ai_action_charges'
end
