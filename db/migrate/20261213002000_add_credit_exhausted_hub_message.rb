class AddCreditExhaustedHubMessage < ActiveRecord::Migration[7.1]
  def up
    account_ids.each do |account_id|
      execute <<~SQL.squish
        INSERT INTO ai_tools_hub_configs (
          account_id, config_type, name, value, default_value, description, is_active, created_at, updated_at
        )
        VALUES (
          #{account_id.to_i}, 'message'::hub_config_type, 'creditExhausted', NULL,
          '{"name":"creditExhausted","type":"message","fallback":"Our AI assistant has run out of credits. A team member will follow up shortly."}'::jsonb,
          'Message shown when the AI credit balance reaches zero', true, now(), now()
        )
        ON CONFLICT (account_id, config_type, name) DO UPDATE
        SET default_value = EXCLUDED.default_value, updated_at = now()
        WHERE COALESCE(ai_tools_hub_configs.default_value->>'fallback', '') = ''
      SQL
    end
  end

  def down
    execute <<~SQL.squish
      DELETE FROM ai_tools_hub_configs
      WHERE config_type = 'message' AND name = 'creditExhausted'
    SQL
  end

  private

  def account_ids
    ids = connection.select_values('SELECT account_id FROM ai_tools_tenant_routes')
    ids << 1 if connection.select_value('SELECT 1 FROM accounts WHERE id = 1')
    ids.map(&:to_i).uniq
  end
end
