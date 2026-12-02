class MoveOpenrouterSettingsToHubConfigs < ActiveRecord::Migration[7.1]
  NAMES = %w[openrouterApiKey openrouterBaseUrl].freeze

  def up
    return unless table_exists?(:n8n_hub_global_vars) && table_exists?(:n8n_hub_configs)

    execute <<~SQL.squish
      INSERT INTO n8n_hub_configs (account_id, config_type, name, value, default_value, description, is_active)
      SELECT account_id, 'setting', name,
             jsonb_build_object('name', name, 'type', 'setting', 'value', value),
             jsonb_build_object('name', name, 'type', 'setting', 'value', value),
             CASE name
               WHEN 'openrouterApiKey' THEN 'Per-account OpenRouter API key (BYOK)'
               ELSE 'Per-account OpenRouter base URL'
             END,
             is_active
      FROM n8n_hub_global_vars
      WHERE name IN ('openrouterApiKey', 'openrouterBaseUrl')
      ON CONFLICT (account_id, config_type, name) DO UPDATE
        SET value = EXCLUDED.value, default_value = EXCLUDED.default_value
        WHERE COALESCE(n8n_hub_configs.value->>'value', '') = ''
    SQL

    execute "DELETE FROM n8n_hub_global_vars WHERE name IN ('openrouterApiKey', 'openrouterBaseUrl')"
  end

  def down
    # The settings are intentionally one-way; restoring global vars would
    # reintroduce the duplicate configuration surface.
  end
end
