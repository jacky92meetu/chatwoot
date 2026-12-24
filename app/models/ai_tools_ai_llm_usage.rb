# One successful LLM or embedding call made through Ai::OpenRouter, with the provider-reported usage and cost.
# == Schema Information
#
# Table name: ai_tools_ai_llm_usages
#
#  id               :bigint           not null, primary key
#  cached_tokens    :bigint           default(0), not null
#  cost_usd         :decimal(12, 8)
#  input_tokens     :bigint           default(0), not null
#  kind             :string           default("chat"), not null
#  model            :string
#  output_tokens    :bigint           default(0), not null
#  reasoning_tokens :bigint           default(0), not null
#  role             :string
#  source           :string
#  created_at       :datetime         not null
#  account_id       :bigint
#  cycle_id         :bigint
#
# Indexes
#
#  index_ai_tools_ai_llm_usages_on_account_created  (account_id,created_at)
#  index_ai_tools_ai_llm_usages_on_cycle_id         (cycle_id)
#
# Foreign Keys
#
#  fk_rails_...  (cycle_id => ai_tools_ai_usage_periods.id) ON DELETE => nullify
#
class AiToolsAiLlmUsage < ApplicationRecord
  self.table_name = 'ai_tools_ai_llm_usages'
end
