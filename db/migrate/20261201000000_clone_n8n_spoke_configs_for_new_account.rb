class CloneN8nSpokeConfigsForNewAccount < ActiveRecord::Migration[7.1]
  # New accounts should start with the template account's dynamic API spokes
  # (e.g. the httpbin demo GET/POST spokes), just like n8n_hub_configs are cloned.
  def up
    replace_clone_function(clone_spokes: true)
  end

  def down
    replace_clone_function(clone_spokes: false)
  end

  private

  def replace_clone_function(clone_spokes:)
    spoke_clone = if clone_spokes
                    <<~SQL
                      INSERT INTO n8n_spoke_configs (
                        account_id, name, description, parameters, api_template, response_template,
                        output_template, ai_data_request_instruction, ai_output_instruction,
                        is_active, created_at, updated_at
                      )
                      SELECT NEW.id, name, description, parameters, api_template, response_template,
                             output_template, ai_data_request_instruction, ai_output_instruction,
                             is_active, now(), now()
                      FROM n8n_spoke_configs
                      WHERE account_id = 1
                        AND is_active IS NOT FALSE
                      ON CONFLICT (account_id, name) DO NOTHING;
                    SQL
                  else
                    ''
                  end

    execute <<~SQL.squish
      CREATE OR REPLACE FUNCTION n8n_clone_hub_configs_for_new_account() RETURNS trigger AS $$
      BEGIN
        IF NEW.id <> 1 THEN
          INSERT INTO n8n_hub_configs (
            account_id, config_type, name, value, default_value, description, is_active, created_at, updated_at
          )
          SELECT NEW.id, config_type, name, value, default_value, description, is_active, now(), now()
          FROM n8n_hub_configs
          WHERE account_id = 1
            AND config_type <> 'rag_site'
            AND NOT (config_type = 'setting' AND name = 'spokeAllowedHosts')
          ON CONFLICT (account_id, config_type, name) DO NOTHING;

          #{spoke_clone}
        END IF;
        RETURN NEW;
      END
      $$ LANGUAGE plpgsql;
    SQL
  end
end
