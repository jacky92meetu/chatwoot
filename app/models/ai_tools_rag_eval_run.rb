# == Schema Information
#
# Table name: ai_tools_rag_eval_runs
#
#  id           :bigint           not null, primary key
#  finished_at  :datetime
#  metrics      :jsonb            not null
#  package_slug :string
#  results      :jsonb            not null
#  started_at   :datetime         not null
#  status       :string           default("running"), not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  account_id   :bigint           not null
#
# Indexes
#
#  index_ai_tools_rag_eval_runs_on_account_id  (account_id)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class AiToolsRagEvalRun < ApplicationRecord
  belongs_to :account

  STATUSES = %w[running completed failed].freeze

  validates :status, inclusion: { in: STATUSES }
end
