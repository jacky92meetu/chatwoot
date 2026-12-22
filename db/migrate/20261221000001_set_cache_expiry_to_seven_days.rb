class SetCacheExpiryToSevenDays < ActiveRecord::Migration[7.1]
  HOURS = 168

  def up
    execute <<~SQL.squish
      UPDATE ai_tools_hub_configs
      SET default_value = jsonb_set(default_value, '{value}', '#{HOURS}'::jsonb),
          value = CASE WHEN value IS NULL OR value = '{}'::jsonb THEN value ELSE jsonb_set(value, '{value}', '#{HOURS}'::jsonb) END,
          updated_at = now()
      WHERE config_type = 'setting' AND name = 'cacheExpiryHours'
    SQL
  end

  def down
    execute <<~SQL.squish
      UPDATE ai_tools_hub_configs
      SET default_value = jsonb_set(default_value, '{value}', '24'::jsonb),
          value = CASE WHEN value IS NULL OR value = '{}'::jsonb THEN value ELSE jsonb_set(value, '{value}', '24'::jsonb) END,
          updated_at = now()
      WHERE config_type = 'setting' AND name = 'cacheExpiryHours'
    SQL
  end
end
