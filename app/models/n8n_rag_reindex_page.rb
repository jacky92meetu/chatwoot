# Durable page checkpoint for a resumable RAG re-index.
# == Schema Information
#
# Table name: n8n_rag_reindex_pages
#
#  id              :bigint           not null, primary key
#  chunk_count     :integer          default(0), not null
#  chunks_embedded :integer          default(0), not null
#  content_hash    :text
#  credits_charged :integer          default(0), not null
#  input_tokens    :bigint           default(0), not null
#  payload         :jsonb            not null
#  site            :text
#  status          :string           default("pending"), not null
#  url             :text             not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  account_id      :bigint           not null
#  hub_config_id   :uuid             not null
#  run_id          :bigint           not null
#
# Indexes
#
#  index_n8n_rag_reindex_pages_on_account_status  (account_id,status)
#  index_n8n_rag_reindex_pages_on_run_url         (run_id,url) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (hub_config_id => n8n_hub_configs.id) ON DELETE => cascade
#  fk_rails_...  (run_id => n8n_rag_index_runs.id) ON DELETE => cascade
#
class N8nRagReindexPage < ApplicationRecord
  self.table_name = 'n8n_rag_reindex_pages'

  STATUSES = %w[pending success reused failed].freeze

  belongs_to :account
  belongs_to :run, class_name: 'N8nRagRun'
  belongs_to :hub_config, class_name: 'N8nHubConfig'

  validates :url, presence: true
  validates :status, inclusion: { in: STATUSES }

  scope :pending, -> { where(status: 'pending') }
  scope :unfinished, -> { where.not(status: %w[success reused]) }

  def chunks
    Array(payload['chunks'])
  end

  def chunks_total
    chunk_count
  end
end
