# One re-index attempt for one RAG source in one index run.
# Cycle limits count these rows by account and billing period. Credit limits
# link each row to the AI credit transaction through its ID.
# == Schema Information
#
# Table name: ai_tools_rag_reindex_usages
#
#  id                :bigint           not null, primary key
#  credits_charged   :integer          default(0), not null
#  embedding_calls   :integer          default(0), not null
#  input_tokens      :bigint           default(0), not null
#  mode              :string           not null
#  period_start      :datetime
#  provider_cost_usd :decimal(12, 8)   default(0.0), not null
#  source_key        :text             not null
#  source_type       :string           default("reindex"), not null
#  created_at        :datetime         not null
#  updated_at        :datetime         not null
#  account_id        :bigint           not null
#  cycle_id          :bigint
#  hub_config_id     :uuid             not null
#  run_id            :bigint
#
# Indexes
#
#  index_ai_tools_rag_reindex_usages_on_account_created  (account_id,created_at)
#  index_ai_tools_rag_reindex_usages_on_account_period   (account_id,period_start)
#  index_ai_tools_rag_reindex_usages_on_cycle_id         (cycle_id)
#  index_ai_tools_rag_reindex_usages_on_run_source       (account_id,hub_config_id,run_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (cycle_id => ai_tools_ai_usage_periods.id) ON DELETE => nullify
#  fk_rails_...  (hub_config_id => ai_tools_rag_sources.id) ON DELETE => cascade
#  fk_rails_...  (run_id => ai_tools_rag_index_runs.id) ON DELETE => cascade
#
class AiToolsRagReindexUsage < ApplicationRecord
  self.table_name = 'ai_tools_rag_reindex_usages'

  MODES = %w[cycle credit].freeze
  SOURCE_TYPES = %w[reindex file].freeze

  belongs_to :account
  belongs_to :hub_config, class_name: 'AiToolsRagSource'
  belongs_to :run, class_name: 'AiToolsRagRun', optional: true

  validates :source_key, :mode, presence: true
  validates :mode, inclusion: { in: MODES }
  validates :source_type, inclusion: { in: SOURCE_TYPES }
end
