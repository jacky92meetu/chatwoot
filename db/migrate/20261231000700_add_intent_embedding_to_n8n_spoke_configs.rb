class AddIntentEmbeddingToN8nSpokeConfigs < ActiveRecord::Migration[7.1]
  def change
    add_column :n8n_spoke_configs, :intent_embedding, :vector, limit: 4096
    add_column :n8n_spoke_configs, :intent_embedding_digest, :string
  end
end
