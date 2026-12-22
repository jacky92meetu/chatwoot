class AddVerificationToAiToolsSpokeConfigs < ActiveRecord::Migration[7.1]
  def change
    add_column :ai_tools_spoke_configs, :verified_at, :datetime
    add_column :ai_tools_spoke_configs, :verified_digest, :string
  end
end
