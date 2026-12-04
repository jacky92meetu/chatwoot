# == Schema Information
#
# Table name: n8n_ai_credit_accounts
#
#  balance    :integer          default(0), not null
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  account_id :bigint           not null, primary key
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class N8nAiCreditAccount < ApplicationRecord
  self.table_name = 'n8n_ai_credit_accounts'
  self.primary_key = 'account_id'

  belongs_to :account
end
