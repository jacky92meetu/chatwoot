# One re-index attempt for one RAG source in one index run.
# Cycle limits count these rows by account and billing period. Credit limits
# link each row to the AI credit transaction through its ID.
# == Schema Information
#
# Table name: n8n_rag_reindex_usages
#
#  id              :bigint           not null, primary key
#  credits_charged :integer          default(0), not null
#  mode            :string           not null
#  period_start    :datetime
#  source_key      :text             not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  account_id      :bigint           not null
#  hub_config_id   :uuid             not null
#  run_id          :bigint           not null
#
# Indexes
#
#  index_n8n_rag_reindex_usages_on_account_period  (account_id,period_start)
#  index_n8n_rag_reindex_usages_on_run_source      (account_id,hub_config_id,run_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (hub_config_id => n8n_hub_configs.id) ON DELETE => cascade
#  fk_rails_...  (run_id => n8n_rag_index_runs.id) ON DELETE => cascade
#
class N8nRagReindexUsage < ApplicationRecord
  self.table_name = 'n8n_rag_reindex_usages'

  MODES = %w[cycle credit].freeze

  belongs_to :account
  belongs_to :hub_config, class_name: 'N8nHubConfig'
  belongs_to :run, class_name: 'N8nRagRun'

  validates :source_key, :mode, presence: true
  validates :mode, inclusion: { in: MODES }
end
