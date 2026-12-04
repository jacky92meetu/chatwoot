# Cumulative RAG embedding tokens for one account and bucket.
# Cycle mode uses a bucket per AI billing period; credit mode uses one bucket.
# == Schema Information
#
# Table name: n8n_rag_embedding_buckets
#
#  id              :bigint           not null, primary key
#  bucket_key      :string           not null
#  credits_charged :integer          default(0), not null
#  period_start    :datetime
#  tokens_used     :bigint           default(0), not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  account_id      :bigint           not null
#
# Indexes
#
#  index_n8n_rag_embedding_buckets_on_account_key  (account_id,bucket_key) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class N8nRagEmbeddingBucket < ApplicationRecord
  self.table_name = 'n8n_rag_embedding_buckets'

  TOKENS_PER_CREDIT = 100_000

  belongs_to :account
  has_many :charges, class_name: 'N8nRagEmbeddingCharge', foreign_key: :bucket_id,
                     inverse_of: :bucket, dependent: :delete_all

  def credits_due
    tokens_used / TOKENS_PER_CREDIT
  end

  def pending_tokens
    tokens_used % TOKENS_PER_CREDIT
  end

  def credits_remaining_until_charge
    TOKENS_PER_CREDIT - pending_tokens
  end
end
