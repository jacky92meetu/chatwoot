# == Schema Information
#
# Table name: ai_tools_rag_embedding_states
#
#  id                        :bigint           not null, primary key
#  dimensions                :integer          default(4096), not null
#  embedding_model           :string
#  embedding_provider_digest :string
#  migrated_at               :datetime
#  status                    :string           default("legacy"), not null
#  created_at                :datetime         not null
#  updated_at                :datetime         not null
#  account_id                :bigint           not null
#
# Indexes
#
#  index_ai_tools_rag_embedding_states_on_account_id  (account_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class AiToolsRagEmbeddingState < ApplicationRecord
  self.table_name = 'ai_tools_rag_embedding_states'

  belongs_to :account

  validates :status, inclusion: { in: %w[legacy migrated] }
  validates :dimensions, numericality: { only_integer: true, greater_than: 0 }
end
