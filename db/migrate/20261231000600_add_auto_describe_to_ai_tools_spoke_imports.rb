class AddAutoDescribeToAiToolsSpokeImports < ActiveRecord::Migration[7.1]
  def change
    add_column :ai_tools_spoke_imports, :auto_describe, :boolean, default: false, null: false
  end
end
