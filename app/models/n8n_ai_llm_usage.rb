# One successful LLM or embedding call made through Ai::OpenRouter, with the provider-reported usage and cost.
# == Schema Information
#
# Table name: n8n_ai_llm_usages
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
#
# Indexes
#
#  index_n8n_ai_llm_usages_on_account_created  (account_id,created_at)
#
class N8nAiLlmUsage < ApplicationRecord
  self.table_name = 'n8n_ai_llm_usages'
end
