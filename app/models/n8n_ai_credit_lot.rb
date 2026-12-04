# == Schema Information
#
# Table name: n8n_ai_credit_lots
#
#  id                    :bigint           not null, primary key
#  amount                :integer          not null
#  expires_at            :datetime
#  remaining             :integer          not null
#  created_at            :datetime         not null
#  updated_at            :datetime         not null
#  account_id            :bigint           not null
#  source_transaction_id :bigint
#
# Indexes
#
#  index_n8n_ai_credit_lots_on_account_expiry  (account_id,expires_at) WHERE (remaining > 0)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class N8nAiCreditLot < ApplicationRecord
  self.table_name = 'n8n_ai_credit_lots'

  belongs_to :account
end
