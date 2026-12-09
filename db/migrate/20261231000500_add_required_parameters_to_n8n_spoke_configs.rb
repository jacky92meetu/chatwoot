class AddRequiredParametersToN8nSpokeConfigs < ActiveRecord::Migration[7.1]
  def change
    add_column :n8n_spoke_configs, :required_parameters, :jsonb, null: false, default: []
  end
end
