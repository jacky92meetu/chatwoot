class AddEmbeddingProviderDigestToRagStates < ActiveRecord::Migration[7.2]
  def change
    add_column :ai_tools_rag_embedding_states, :embedding_provider_digest, :string
  end
end
