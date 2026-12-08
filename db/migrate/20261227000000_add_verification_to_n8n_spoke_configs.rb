class AddVerificationToN8nSpokeConfigs < ActiveRecord::Migration[7.1]
  def change
    add_column :n8n_spoke_configs, :verified_at, :datetime
    add_column :n8n_spoke_configs, :verified_digest, :string
  end
end
