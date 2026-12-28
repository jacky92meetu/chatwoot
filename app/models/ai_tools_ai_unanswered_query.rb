# A customer question the AI hub could not answer from the knowledge base.
# Used by admins to review gaps and add more RAG sources.
# == Schema Information
#
# Table name: ai_tools_ai_unanswered_queries
#
#  id                           :bigint           not null, primary key
#  agent_reply_signature        :string
#  ai_analysis                  :jsonb            not null
#  analysed_at                  :datetime
#  analysis_cost_usd            :decimal(12, 8)
#  attempts                     :integer
#  context_count                :integer
#  fix_analysis_count           :integer          default(0), not null
#  fix_approved_at              :datetime
#  fix_auto                     :boolean          default(FALSE), not null
#  fix_auto_approved            :boolean          default(FALSE), not null
#  fix_credits_charged          :integer          default(0), not null
#  fix_queued_at                :datetime
#  fix_status                   :string
#  handoff_requested            :boolean          default(FALSE), not null
#  intent                       :string
#  model                        :string
#  origin                       :string           default("conversation"), not null
#  outcome                      :string
#  question                     :text             not null
#  question_embedding           :jsonb
#  question_embedding_signature :string
#  question_normalized          :text             not null
#  rag_sources                  :jsonb            not null
#  reason                       :string           not null
#  resolved_at                  :datetime
#  route                        :string
#  source                       :string
#  status                       :string           default("open"), not null
#  created_at                   :datetime         not null
#  updated_at                   :datetime         not null
#  account_id                   :bigint           not null
#  conversation_id              :bigint
#  cycle_id                     :bigint
#  fix_approved_by_id           :bigint
#  inbox_id                     :bigint
#  resolved_by_id               :bigint
#  source_message_id            :bigint
#
# Indexes
#
#  index_ai_tools_ai_unanswered_on_account_created     (account_id,created_at)
#  index_ai_tools_ai_unanswered_on_account_fix_status  (account_id,fix_status)
#  index_ai_tools_ai_unanswered_on_account_origin      (account_id,origin)
#  index_ai_tools_ai_unanswered_on_account_question    (account_id,question_normalized)
#  index_ai_tools_ai_unanswered_on_account_reason      (account_id,reason)
#  index_ai_tools_ai_unanswered_on_account_status      (account_id,status,created_at)
#  index_ai_tools_ai_unanswered_on_source_message      (account_id,source_message_id) UNIQUE WHERE (source_message_id IS NOT NULL)
#  index_ai_tools_ai_unanswered_queries_on_cycle_id    (cycle_id)
#  index_ai_unanswered_on_embedding_signature          (account_id,status,question_embedding_signature,created_at)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (cycle_id => ai_tools_ai_usage_periods.id) ON DELETE => nullify
#
class AiToolsAiUnansweredQuery < ApplicationRecord
  self.table_name = 'ai_tools_ai_unanswered_queries'

  attribute :status, :string, default: 'open'

  STATUSES = %w[open resolved ignored].freeze
  ORIGINS = %w[conversation playground].freeze
  REASONS = %w[
    no_rag_sources no_docs no_context empty_question empty_response model_no_answer
    reasoning_leak safety_classifier answer_too_long llm_error
  ].freeze
  OUTCOMES = %w[fallback_reply handoff quota_blocked error].freeze
  FIX_STATUSES = %w[queued analyzing ready failed approved rejected].freeze
  FIX_BUSY_STATUSES = %w[queued analyzing approved].freeze
  # A gap gets one AI analysis only; just a failed (uncharged) attempt can be retried.
  AI_FIX_USED_STATUSES = %w[queued analyzing ready approved rejected].freeze
  # Reasons where more or better knowledge-base content can fix the answer.
  ANALYZABLE_REASONS = %w[no_docs no_context model_no_answer answer_too_long empty_response reasoning_leak].freeze

  belongs_to :account

  validates :question, :question_normalized, :reason, presence: true
  validates :status, inclusion: { in: STATUSES }

  scope :latest_first, -> { order(created_at: :desc, id: :desc) }
  # Questions customers keep asking come first, so the review queue starts with the most repeated gaps.
  scope :most_repeated_first, lambda {
    order(Arel.sql('(SELECT COUNT(*) FROM ai_tools_ai_unanswered_queries repeats WHERE repeats.account_id = ' \
                   'ai_tools_ai_unanswered_queries.account_id AND repeats.question_normalized = ' \
                   'ai_tools_ai_unanswered_queries.question_normalized) DESC'), created_at: :desc, id: :desc)
  }
  def self.normalize(text)
    text.to_s.downcase.squish
  end

  def analyzable?
    ANALYZABLE_REASONS.include?(reason) && outcome != 'quota_blocked'
  end

  def question_occurrences
    self.class.where(account_id: account_id, question_normalized: question_normalized).count
  end

  def previous_approved_fix?
    self.class.where(account_id: account_id, question_normalized: question_normalized)
              .where.not(id: id).exists?(fix_status: 'approved')
  end

  # An uncharged analysis may be repeated once the admin supplies a data URL, so a spoke can be suggested.
  # Whether another AI analysis may be queued. A superadmin cap of 0 means unlimited.
  def analysis_allowed?
    return true if fix_status == 'failed'
    return false unless fix_status.blank? || %w[ready rejected].include?(fix_status)

    limit = Ai::GapSettings.for(account_id)['maxAnalysesPerQuestion'].to_i
    limit.zero? || question_analysis_count < limit
  end

  # Analyses already used on this question, across its duplicate rows, so reverting or reopening a fix never refunds them.
  def question_analysis_count
    self.class.where(account_id: account_id, question_normalized: question_normalized).sum(:fix_analysis_count)
  end

  # Analyses queued in the last 24 hours, manual and auto. A superadmin cap of 0 means no limit.
  def daily_analysis_cap_reached?
    self.class.daily_analysis_limit(account_id)[:reached]
  end

  def self.daily_analysis_limit(account_id)
    limit = Ai::GapSettings.for(account_id)['maxAnalysesPerDay'].to_i
    runs = limit.positive? ? AiToolsAiGapAnalysisRun.where(account_id: account_id).where('created_at >= ?', 1.day.ago) : AiToolsAiGapAnalysisRun.none
    used = runs.count
    reached = limit.positive? && used >= limit
    # The run that frees a slot is the (used - limit + 1)th oldest one.
    freeing = reached ? runs.order(:created_at).offset(used - limit).pick(:created_at) : nil
    { limit: limit, used: used, reached: reached,
      seconds_until_available: freeing ? [(freeing + 1.day - Time.current).ceil, 0].max : 0 }
  end

  # Returns true when the gap was queued, subject to the per-question analysis cap.
  def queue_analysis!(auto: false, data_url: nil)
    allowed = auto ? Ai::GapFeature.auto_fix_enabled?(account_id) : Ai::GapFeature.fix_enabled?(account_id)
    return false if !allowed || daily_analysis_cap_reached?

    queued = false
    with_lock do
      if analysis_allowed?
        attrs = { fix_status: 'queued', fix_auto: auto, fix_queued_at: Time.current, fix_analysis_count: fix_analysis_count + 1 }
        attrs[:ai_analysis] = { 'data_url' => data_url.to_s.strip.first(2000) } if data_url.to_s.strip.present?
        update!(attrs)
        AiToolsAiGapAnalysisRun.create!(account_id: account_id, query_id: id, auto: auto, created_at: attrs[:fix_queued_at])
        queued = true
      end
    end
    Ai::GapAnalysisJob.perform_later(id, auto) if queued
    queued
  end
end
