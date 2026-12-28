# One approved knowledge gap answer. Each entry is indexed on its own (see Ai::RagIndexer.index_entry), so approving or
# reverting a fix never rewrites a shared file.
# == Schema Information
#
# Table name: ai_tools_ai_gap_faq_entries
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
#  index_ai_tools_ai_gap_faq_entries_on_account_question  (account_id,question_normalized)
#  index_ai_tools_ai_gap_faq_entries_on_query_id          (query_id)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class AiToolsAiGapFaqEntry < ApplicationRecord
  self.table_name = 'ai_tools_ai_gap_faq_entries'

  ORIGINS = %w[ai agent manual].freeze

  belongs_to :account
  has_many :query_aliases, class_name: 'AiToolsAiGapQueryAlias', foreign_key: :faq_entry_id,
                           inverse_of: :faq_entry, dependent: :destroy

  validates :question, :answer, :question_normalized, presence: true
  validates :origin, inclusion: { in: ORIGINS }

  before_validation { self.question_normalized = AiToolsAiUnansweredQuery.normalize(question).first(500) }

  def indexed_text
    aliases = query_aliases.order(:id).pluck(:question)
    alternate_questions = aliases.any? ? "\n\nAlso asked as:\n#{aliases.map { |item| "- #{item}" }.join("\n")}" : ''
    "## #{question}\n#{answer}#{alternate_questions}"
  end
end
