class AddRequiredParametersToAiToolsSpokeConfigs < ActiveRecord::Migration[7.1]
  def change
    add_column :ai_tools_spoke_configs, :required_parameters, :jsonb, null: false, default: []
  end
end
