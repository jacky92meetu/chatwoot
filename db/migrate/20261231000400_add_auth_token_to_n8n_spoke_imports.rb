class AddAuthTokenToN8nSpokeImports < ActiveRecord::Migration[7.1]
  def up
    add_column :n8n_spoke_imports, :auth_token, :text

    # Moves existing tokens off the shared global variables so each import keeps its own.
    execute <<~SQL.squish
      UPDATE n8n_spoke_imports i
      SET auth_token = v.value #>> '{}'
      FROM n8n_hub_global_vars v
      WHERE v.account_id = i.account_id AND v.name = i.auth_global_var_name AND i.auth_type <> 'none'
    SQL
    execute <<~SQL.squish
      DELETE FROM n8n_hub_global_vars v
      USING n8n_spoke_imports i
      WHERE v.account_id = i.account_id AND v.name = i.auth_global_var_name AND i.auth_type <> 'none'
    SQL
  end

  def down
    remove_column :n8n_spoke_imports, :auth_token
  end
end
