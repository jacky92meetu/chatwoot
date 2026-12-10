class AddAutoDescribeToN8nSpokeImports < ActiveRecord::Migration[7.1]
  def change
    add_column :n8n_spoke_imports, :auto_describe, :boolean, default: false, null: false
  end
end
