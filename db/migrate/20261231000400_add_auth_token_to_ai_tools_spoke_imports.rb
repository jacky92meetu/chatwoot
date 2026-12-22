class AddAuthTokenToAiToolsSpokeImports < ActiveRecord::Migration[7.1]
  def up
    add_column :ai_tools_spoke_imports, :auth_token, :text

    # Moves existing tokens off the shared global variables so each import keeps its own.
    execute <<~SQL.squish
      UPDATE ai_tools_spoke_imports i
      SET auth_token = v.value #>> '{}'
      FROM ai_tools_hub_global_vars v
      WHERE v.account_id = i.account_id AND v.name = i.auth_global_var_name AND i.auth_type <> 'none'
    SQL
    execute <<~SQL.squish
      DELETE FROM ai_tools_hub_global_vars v
      USING ai_tools_spoke_imports i
      WHERE v.account_id = i.account_id AND v.name = i.auth_global_var_name AND i.auth_type <> 'none'
    SQL
  end

  def down
    remove_column :ai_tools_spoke_imports, :auth_token
  end
end
