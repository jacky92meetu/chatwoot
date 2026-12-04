# == Schema Information
#
# Table name: n8n_ai_credit_transactions
#
#  id             :bigint           not null, primary key
#  balance_after  :integer          not null
#  delta          :integer          not null
#  note           :text
#  reason         :string           not null
#  reference_type :string
#  target_balance :integer
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  account_id     :bigint           not null
#  actor_id       :bigint
#  lot_id         :bigint
#  reference_id   :bigint
#
# Indexes
#
#  index_n8n_ai_credit_transactions_on_account_created  (account_id,created_at)
#  index_n8n_ai_credit_transactions_on_reference        (account_id,reference_type,reference_id) UNIQUE WHERE (reference_id IS NOT NULL)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class N8nAiCreditTransaction < ApplicationRecord
  self.table_name = 'n8n_ai_credit_transactions'

  belongs_to :account
end
