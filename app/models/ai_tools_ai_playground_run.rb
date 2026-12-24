# One AI playground reply that made at least one paid LLM call; used for the daily playground limit and the cost report.
# == Schema Information
#
# Table name: ai_tools_ai_playground_runs
#
#  id         :bigint           not null, primary key
#  cost_usd   :decimal(12, 8)   default(0.0), not null
#  llm_calls  :integer          default(0), not null
#  created_at :datetime         not null
#  account_id :bigint           not null
#  cycle_id   :bigint
#
# Indexes
#
#  index_ai_tools_ai_playground_runs_on_account_created  (account_id,created_at)
#  index_ai_tools_ai_playground_runs_on_cycle_id         (cycle_id)
#
# Foreign Keys
#
#  fk_rails_...  (cycle_id => ai_tools_ai_usage_periods.id) ON DELETE => nullify
#
class AiToolsAiPlaygroundRun < ApplicationRecord
  self.table_name = 'ai_tools_ai_playground_runs'
end
