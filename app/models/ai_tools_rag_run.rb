# == Schema Information
#
# Table name: ai_tools_rag_index_runs
#
#  id                                                        :bigint           not null, primary key
#  chunks                                                    :integer
#  chunks_embedded                                           :integer
#  chunks_reused                                             :integer
#  crawl_summary                                             :jsonb            not null
#  current_page                                              :text
#  current_site                                              :text
#  embedding_credits_charged                                 :integer          default(0), not null
#  embedding_migration_digest                                :string
#  embedding_tokens                                          :bigint           default(0), not null
#  error                                                     :text
#  finished_at                                               :timestamptz
#  fresh                                                     :boolean          default(FALSE), not null
#  page_list                                                 :jsonb
#  pages                                                     :integer
#  pages_changed                                             :integer
#  pages_done                                                :integer
#  pages_reused                                              :integer
#  pages_total                                               :integer
#  pause_reason                                              :text
#  paused_at                                                 :timestamptz
#  pending_chunks                                            :integer          default(0), not null
#  pending_pages                                             :integer          default(0), not null
#  per_site                                                  :jsonb
#  progress_at                                               :datetime
#  removed_urls                                              :jsonb            not null
#  requested_by                                              :bigint
#  stage                                                     :string
#  started_at                                                :timestamptz      not null
#  status                                                    :text             not null
#  account_id(Chatwoot tenant account owning this index run) :bigint           not null
#  ai_tools_execution_id                                     :text
#
# Indexes
#
#  ai_tools_rag_index_runs_account_idx      (account_id,id DESC)
#  ai_tools_rag_index_runs_one_paused_idx   (account_id) UNIQUE WHERE (status = 'paused'::text)
#  ai_tools_rag_index_runs_one_running_idx  (account_id) UNIQUE WHERE (status = 'running'::text)
#
# Foreign Keys
#
#  ai_tools_rag_index_runs_account_fk  (account_id => accounts.id) ON DELETE => cascade
#
class AiToolsRagRun < ApplicationRecord
  self.table_name = 'ai_tools_rag_index_runs'

  STATUSES = %w[running paused success failed].freeze
  STALE_AFTER = 2.hours
  STALE_AFTER_BATCH = 26.hours
  PAUSED_STALE_AFTER = 30.days

  belongs_to :account
  has_many :reindex_pages, class_name: 'AiToolsRagReindexPage', foreign_key: :run_id, dependent: :delete_all, inverse_of: :run

  scope :running, -> { where(status: 'running') }
  scope :paused, -> { where(status: 'paused') }
  scope :latest_first, -> { order(id: :desc) }

  # A run that never reported back (ai_tools restarted, webhook lost) must not block new runs forever.
  # A paused run is intentionally kept so a top-up can resume it; only expire it after a long idle period.
  # Use the progress heartbeat, not started_at: a large crawl can legitimately run for hours.
  def self.expire_stale!(account_id, batch: false)
    limit = batch ? STALE_AFTER_BATCH : STALE_AFTER
    stale_running = running.where(account_id: account_id)
                           .where('COALESCE(progress_at, started_at) < ?', limit.ago)
    if stale_running.exists?
      stale_running.update_all(status: 'failed', finished_at: Time.current,
                               error: 'The run stopped reporting progress and was marked as failed.')
    end

    stale_paused = paused.where(account_id: account_id).where(paused_at: ...PAUSED_STALE_AFTER.ago)
    return unless stale_paused.exists?

    stale_paused.update_all(status: 'failed', finished_at: Time.current,
                            error: 'The paused run expired before credits were added.')
  end

  def paused?
    status == 'paused'
  end

  def duration_seconds
    return nil unless finished_at

    (finished_at - started_at).round
  end
end
