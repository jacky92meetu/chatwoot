class AddPiiGuardEnabledSetting < ActiveRecord::Migration[7.1]
  # PII Guard becomes opt-in. Every existing account gets the setting explicitly disabled;
  # new accounts inherit account 1's row through the ai_tools_clone_hub_configs_for_new_account trigger.
  def up
    execute <<~SQL.squish
      INSERT INTO ai_tools_hub_configs (account_id, config_type, name, value, default_value, description, is_active, created_at, updated_at)
      SELECT id, 'setting', 'piiGuardEnabled', '{}'::jsonb,
             '{"name":"piiGuardEnabled","type":"setting","value":false}'::jsonb,
             'Redact personal data from customer messages before they are sent to the LLM (disabled by default).',
             TRUE, now(), now()
      FROM accounts
      ON CONFLICT (account_id, config_type, name) DO NOTHING
    SQL
  end

  def down
    execute "DELETE FROM ai_tools_hub_configs WHERE config_type = 'setting' AND name = 'piiGuardEnabled'"
  end
end
