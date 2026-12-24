# Cumulative RAG embedding tokens for one account and bucket.
# Cycle mode uses a bucket per AI billing period; credit mode uses one bucket.
# == Schema Information
#
# Table name: ai_tools_rag_embedding_buckets
#
#  id              :bigint           not null, primary key
#  bucket_key      :string           not null
#  credits_charged :integer          default(0), not null
#  period_start    :datetime
#  tokens_used     :bigint           default(0), not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  account_id      :bigint           not null
#  cycle_id        :bigint
#
# Indexes
#
#  index_ai_tools_rag_embedding_buckets_on_account_key  (account_id,bucket_key) UNIQUE
#  index_ai_tools_rag_embedding_buckets_on_cycle_id     (cycle_id)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (cycle_id => ai_tools_ai_usage_periods.id) ON DELETE => nullify
#
class AiToolsRagEmbeddingBucket < ApplicationRecord
  self.table_name = 'ai_tools_rag_embedding_buckets'

  belongs_to :account
  has_many :charges, class_name: 'AiToolsRagEmbeddingCharge', foreign_key: :bucket_id,
                     inverse_of: :bucket, dependent: :delete_all
end
