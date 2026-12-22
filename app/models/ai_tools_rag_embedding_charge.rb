# One idempotent charge block for a RAG embedding bucket.
# == Schema Information
#
# Table name: ai_tools_rag_embedding_charges
#
#  id           :bigint           not null, primary key
#  block_number :integer          not null
#  credits      :integer          default(0), not null
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  account_id   :bigint           not null
#  bucket_id    :bigint           not null
#
# Indexes
#
#  index_ai_tools_rag_embedding_charges_on_bucket_block  (bucket_id,block_number) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (bucket_id => ai_tools_rag_embedding_buckets.id) ON DELETE => cascade
#
class AiToolsRagEmbeddingCharge < ApplicationRecord
  self.table_name = 'ai_tools_rag_embedding_charges'

  belongs_to :account
  belongs_to :bucket, class_name: 'AiToolsRagEmbeddingBucket'
end
