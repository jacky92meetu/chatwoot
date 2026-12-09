class AddAuthToN8nSpokeImports < ActiveRecord::Migration[7.1]
  def change
    add_column :n8n_spoke_imports, :auth_type, :string, null: false, default: 'none'
    add_column :n8n_spoke_imports, :auth_name, :string
    add_column :n8n_spoke_imports, :auth_prefix, :string
    add_column :n8n_spoke_imports, :auth_body_template, :text
    add_column :n8n_spoke_imports, :auth_global_var_name, :string
  end
end
