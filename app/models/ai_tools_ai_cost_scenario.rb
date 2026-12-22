# A super-admin saved AI cost calculator form (inputs) and its calculated result.
# == Schema Information
#
# Table name: ai_tools_ai_cost_scenarios
#
#  id            :bigint           not null, primary key
#  inputs        :jsonb            not null
#  name          :string           not null
#  result        :jsonb            not null
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  created_by_id :bigint
#
class AiToolsAiCostScenario < ApplicationRecord
  self.table_name = 'ai_tools_ai_cost_scenarios'

  validates :name, presence: true, length: { maximum: 120 }
end
