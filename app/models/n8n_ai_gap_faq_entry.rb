# One approved knowledge gap answer. Each entry is indexed on its own (see Ai::RagIndexer.index_entry), so approving or
# reverting a fix never rewrites a shared file.
# == Schema Information
#
# Table name: n8n_ai_gap_faq_entries
#
#  id                  :bigint           not null, primary key
#  answer              :text             not null
#  auto_approved       :boolean          default(FALSE), not null
#  origin              :string           default("ai"), not null
#  question            :text             not null
#  question_normalized :string           not null
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  account_id          :bigint           not null
#  conversation_id     :bigint
#  created_by_id       :bigint
#  query_id            :bigint
#
# Indexes
#
#  index_n8n_ai_gap_faq_entries_on_account_question  (account_id,question_normalized)
#  index_n8n_ai_gap_faq_entries_on_query_id          (query_id)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class N8nAiGapFaqEntry < ApplicationRecord
  self.table_name = 'n8n_ai_gap_faq_entries'

  ORIGINS = %w[ai agent manual].freeze

  belongs_to :account

  validates :question, :answer, :question_normalized, presence: true
  validates :origin, inclusion: { in: ORIGINS }

  before_validation { self.question_normalized = N8nAiUnansweredQuery.normalize(question).first(500) }

  def indexed_text
    "## #{question}\n#{answer}"
  end
end
