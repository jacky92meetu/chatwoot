# == Schema Information
#
# Table name: ai_tools_ai_credit_accounts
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
class AiToolsAiCreditAccount < ApplicationRecord
  self.table_name = 'ai_tools_ai_credit_accounts'
  self.primary_key = 'account_id'

  belongs_to :account
end
