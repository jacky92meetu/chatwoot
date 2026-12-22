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
#
# Indexes
#
#  index_ai_tools_ai_playground_runs_on_account_created  (account_id,created_at)
#
class AiToolsAiPlaygroundRun < ApplicationRecord
  self.table_name = 'ai_tools_ai_playground_runs'
end
