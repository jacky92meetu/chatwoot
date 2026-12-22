# One queued AI analysis of a knowledge gap, manual or automatic. Used for the per-day analysis limit,
# because the same gap can be analysed more than once (for example again after adding a data URL).
# == Schema Information
#
# Table name: ai_tools_ai_gap_analysis_runs
#
#  id         :bigint           not null, primary key
#  auto       :boolean          default(FALSE), not null
#  created_at :datetime         not null
#  account_id :bigint           not null
#  query_id   :bigint
#
# Indexes
#
#  index_ai_tools_ai_gap_analysis_runs_on_account_created  (account_id,created_at)
#
class AiToolsAiGapAnalysisRun < ApplicationRecord
  self.table_name = 'ai_tools_ai_gap_analysis_runs'
end
