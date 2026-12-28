# An alternate customer wording saved with an approved FAQ entry.
# == Schema Information
#
# Table name: ai_tools_ai_gap_query_aliases
#
#  id                  :bigint           not null, primary key
#  normalized_question :string           not null
#  origin              :string           default("generated"), not null
#  question            :text             not null
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  account_id          :bigint           not null
#  faq_entry_id        :bigint           not null
#
# Indexes
#
#  index_ai_tools_ai_gap_query_aliases_on_account_id    (account_id)
#  index_ai_tools_ai_gap_query_aliases_on_faq_entry_id  (faq_entry_id)
#  index_gap_query_aliases_on_account_question          (account_id,normalized_question)
#  index_gap_query_aliases_on_entry_question            (faq_entry_id,normalized_question) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (faq_entry_id => ai_tools_ai_gap_faq_entries.id) ON DELETE => cascade
#
class AiToolsAiGapQueryAlias < ApplicationRecord
  self.table_name = 'ai_tools_ai_gap_query_aliases'

  ORIGINS = %w[generated manual].freeze

  belongs_to :account
  belongs_to :faq_entry, class_name: 'AiToolsAiGapFaqEntry', inverse_of: :query_aliases

  validates :question, :normalized_question, presence: true
  validates :origin, inclusion: { in: ORIGINS }
  validates :normalized_question, uniqueness: { scope: :faq_entry_id }

  before_validation do
    self.normalized_question = AiToolsAiUnansweredQuery.normalize(question).first(500)
  end
end
