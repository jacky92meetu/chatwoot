# A customer question the AI hub could not answer from the knowledge base.
# Used by admins to review gaps and add more RAG sources.
# == Schema Information
#
# Table name: n8n_ai_unanswered_queries
#
#  id                  :bigint           not null, primary key
#  attempts            :integer
#  context_count       :integer
#  handoff_requested   :boolean          default(FALSE), not null
#  intent              :string
#  model               :string
#  outcome             :string
#  question            :text             not null
#  question_normalized :text             not null
#  rag_sources         :jsonb            not null
#  reason              :string           not null
#  resolved_at         :datetime
#  route               :string
#  source              :string
#  status              :string           default("open"), not null
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  account_id          :bigint           not null
#  conversation_id     :bigint
#  inbox_id            :bigint
#  resolved_by_id      :bigint
#  source_message_id   :bigint
#
# Indexes
#
#  index_n8n_ai_unanswered_on_account_created   (account_id,created_at)
#  index_n8n_ai_unanswered_on_account_question  (account_id,question_normalized)
#  index_n8n_ai_unanswered_on_account_reason    (account_id,reason)
#  index_n8n_ai_unanswered_on_account_status    (account_id,status,created_at)
#  index_n8n_ai_unanswered_on_source_message    (account_id,source_message_id) UNIQUE WHERE (source_message_id IS NOT NULL)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class N8nAiUnansweredQuery < ApplicationRecord
  self.table_name = 'n8n_ai_unanswered_queries'

  attribute :status, :string, default: 'open'

  STATUSES = %w[open resolved ignored].freeze
  REASONS = %w[
    no_rag_sources no_docs no_context empty_question empty_response model_no_answer
    reasoning_leak safety_classifier answer_too_long llm_error
  ].freeze
  OUTCOMES = %w[fallback_reply handoff quota_blocked error].freeze

  belongs_to :account

  validates :question, :question_normalized, :reason, presence: true
  validates :status, inclusion: { in: STATUSES }

  scope :latest_first, -> { order(created_at: :desc, id: :desc) }

  def self.normalize(text)
    text.to_s.downcase.squish
  end
end
