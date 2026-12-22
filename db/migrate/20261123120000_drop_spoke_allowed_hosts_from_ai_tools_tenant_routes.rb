class DropSpokeAllowedHostsFromAiToolsTenantRoutes < ActiveRecord::Migration[7.1]
  # The spoke host allowlist moved to ai_tools_hub_configs (config_type=setting,
  # name=spokeAllowedHosts) so it can be managed from Chatwoot -> Settings -> ai_tools
  # -> Hub configs. AiTools::SpokeUrlGuard and the Hub Router both read it from there.
  def up
    return unless column_exists?(:ai_tools_tenant_routes, :spoke_allowed_hosts)

    remove_column :ai_tools_tenant_routes, :spoke_allowed_hosts
  end

  def down
    return if column_exists?(:ai_tools_tenant_routes, :spoke_allowed_hosts)

    add_column :ai_tools_tenant_routes, :spoke_allowed_hosts, :text, array: true, null: false, default: []
  end
end
