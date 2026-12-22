class AddIntentEmbeddingToAiToolsSpokeConfigs < ActiveRecord::Migration[7.1]
  def change
    add_column :ai_tools_spoke_configs, :intent_embedding, :vector, limit: 4096
    add_column :ai_tools_spoke_configs, :intent_embedding_digest, :string
  end
end
