class ExcludeOpenrouterSettingsFromAccountClone < ActiveRecord::Migration[7.1]
  # OpenRouter BYOK is per account. New accounts must not inherit the template
  # account's key/base URL through the hub-config clone trigger.
  def up
    return unless table_exists?(:ai_tools_hub_configs) && table_exists?(:ai_tools_spoke_configs)

    replace_clone_function(exclude_openrouter: true)
  end

  def down
    return unless table_exists?(:ai_tools_hub_configs) && table_exists?(:ai_tools_spoke_configs)

    replace_clone_function(exclude_openrouter: false)
  end

  private

  def replace_clone_function(exclude_openrouter:)
    setting_filter = if exclude_openrouter
                       "AND NOT (config_type = 'setting' AND name IN ('spokeAllowedHosts', 'openrouterApiKey', 'openrouterBaseUrl'))"
                     else
                       "AND NOT (config_type = 'setting' AND name = 'spokeAllowedHosts')"
                     end

    execute <<~SQL
      CREATE OR REPLACE FUNCTION ai_tools_clone_hub_configs_for_new_account() RETURNS trigger AS $$
      BEGIN
        IF NEW.id <> 1 THEN
          INSERT INTO ai_tools_hub_configs (
            account_id, config_type, name, value, default_value, description, is_active, created_at, updated_at
          )
          SELECT NEW.id, config_type, name, value, default_value, description, is_active, now(), now()
          FROM ai_tools_hub_configs
          WHERE account_id = 1
            AND config_type <> 'rag_site'
            #{setting_filter}
          ON CONFLICT (account_id, config_type, name) DO NOTHING;

          INSERT INTO ai_tools_spoke_configs (
            account_id, name, description, parameters, api_template, response_template,
            output_template, ai_data_request_instruction, ai_output_instruction,
            is_active, created_at, updated_at
          )
          SELECT NEW.id, name, description, parameters, api_template, response_template,
                 output_template, ai_data_request_instruction, ai_output_instruction,
                 is_active, now(), now()
          FROM ai_tools_spoke_configs
          WHERE account_id = 1
            AND is_active IS NOT FALSE
          ON CONFLICT (account_id, name) DO NOTHING;
        END IF;
        RETURN NEW;
      END
      $$ LANGUAGE plpgsql;
    SQL
  end
end
