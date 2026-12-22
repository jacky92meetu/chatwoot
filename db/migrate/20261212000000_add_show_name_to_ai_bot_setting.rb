class AddShowNameToAiBotSetting < ActiveRecord::Migration[7.1]
  def up
    execute <<~SQL.squish
      UPDATE ai_tools_hub_configs
      SET value = value || '{"showName": ""}'::jsonb,
          default_value = COALESCE(default_value, '{}'::jsonb) || '{"showName": ""}'::jsonb
      WHERE config_type = 'setting'
        AND name = 'aiBotEnabled'
        AND NOT (COALESCE(value, default_value) ? 'showName')
    SQL
  end

  def down
    execute <<~SQL.squish
      UPDATE ai_tools_hub_configs
      SET value = value - 'showName',
          default_value = COALESCE(default_value, '{}'::jsonb) - 'showName'
      WHERE config_type = 'setting'
        AND name = 'aiBotEnabled'
    SQL
  end
end
