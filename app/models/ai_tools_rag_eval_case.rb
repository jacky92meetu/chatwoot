# == Schema Information
#
# Table name: ai_tools_rag_eval_cases
#
#  id              :bigint           not null, primary key
#  expected_answer :text             not null
#  expected_source :text             not null
#  is_active       :boolean          default(TRUE), not null
#  name            :string           not null
#  question        :text             not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  account_id      :bigint           not null
#
# Indexes
#
#  index_ai_tools_rag_eval_cases_on_account_id           (account_id)
#  index_ai_tools_rag_eval_cases_on_account_id_and_name  (account_id,name) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class AiToolsRagEvalCase < ApplicationRecord
  belongs_to :account

  validates :name, :question, presence: true
end
