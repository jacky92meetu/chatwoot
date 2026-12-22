# Tracks the asynchronous extraction/indexing of an uploaded local RAG file.
# == Schema Information
#
# Table name: ai_tools_rag_uploads
#
#  id           :bigint           not null, primary key
#  byte_size    :integer          default(0), not null
#  chunks       :integer          default(0), not null
#  content_type :string
#  error        :text
#  filename     :string           not null
#  finished_at  :timestamptz
#  pages        :integer          default(0), not null
#  progress     :integer          default(0), not null
#  raw_content  :binary
#  stage        :string
#  started_at   :timestamptz
#  status       :string           default("queued"), not null
#  total        :integer          default(1), not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  account_id   :bigint           not null
#  source_id    :uuid             not null
#
# Indexes
#
#  index_ai_tools_rag_uploads_on_account_id                 (account_id)
#  index_ai_tools_rag_uploads_on_account_id_and_created_at  (account_id,created_at)
#  index_ai_tools_rag_uploads_on_source_id                  (source_id)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (source_id => ai_tools_rag_sources.id) ON DELETE => cascade
#
class AiToolsRagUpload < ApplicationRecord
  self.table_name = 'ai_tools_rag_uploads'

  STATUSES = %w[queued extracting indexing success failed].freeze

  belongs_to :account
  belongs_to :source, class_name: 'AiToolsRagSource', foreign_key: :source_id

  validates :filename, presence: true
  validates :status, inclusion: { in: STATUSES }

  scope :latest_first, -> { order(id: :desc) }
  STALE_AFTER = 2.hours

  def self.expire_stale!(account_id)
    where(account_id: account_id, status: %w[queued extracting indexing])
      .where('updated_at < ?', STALE_AFTER.ago)
      .update_all(status: 'failed', stage: 'failed',
                  error: 'The upload stopped reporting progress and was marked as failed.',
                  finished_at: Time.current)
  end

  def active?
    %w[queued extracting indexing].include?(status)
  end

  def progress_percent
    return 100 if status == 'success'
    return 0 if total.to_i <= 0

    ((progress.to_i.to_f / total.to_i) * 100).clamp(0, 100).round
  end
end
