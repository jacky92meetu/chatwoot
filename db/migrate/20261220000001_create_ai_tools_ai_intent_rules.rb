class CreateAiToolsAiIntentRules < ActiveRecord::Migration[7.1]
  # Keyword-routing intents (no direct reply, no spoke, not the default) move out of the
  # ai_tools_hub_configs JSON into a real table so admins can edit them. Direct intents
  # (greeting, handoff, simple_chat) stay in hub config. Account 1 rows are the sample
  # copied into every new account by the clone trigger.
  def up
    create_table :ai_tools_ai_intent_rules do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, limit: 100, null: false
      t.text :description
      t.jsonb :keywords, null: false, default: []
      t.boolean :is_active, null: false, default: true
      t.timestamps
    end
    add_index :ai_tools_ai_intent_rules, %i[account_id name], unique: true, name: 'index_ai_tools_ai_intent_rules_on_account_and_name'

    move_hub_intents
    replace_clone_function(clone_rules: true)
  end

  def down
    replace_clone_function(clone_rules: false)
    execute <<~SQL.squish
      INSERT INTO ai_tools_hub_configs (account_id, config_type, name, value, default_value, description, is_active, created_at, updated_at)
      SELECT account_id, 'intent', name, '{}'::jsonb,
             jsonb_build_object('name', name, 'type', 'intent', 'description', COALESCE(description, ''), 'keywords', keywords),
             COALESCE(description, ''), is_active, now(), now()
      FROM ai_tools_ai_intent_rules
      ON CONFLICT (account_id, config_type, name) DO NOTHING
    SQL
    drop_table :ai_tools_ai_intent_rules
  end

  private

  def move_hub_intents
    movable = <<~SQL.squish
      SELECT id, account_id, name, description AS column_description, is_active,
             CASE WHEN value IS NULL OR value = '{}'::jsonb THEN default_value ELSE value END AS effective
      FROM ai_tools_hub_configs WHERE config_type = 'intent'
    SQL
    condition = <<~SQL.squish
      COALESCE((effective->>'direct')::boolean, FALSE) = FALSE
      AND COALESCE((effective->>'default')::boolean, FALSE) = FALSE
      AND COALESCE(effective->>'spoke', '') = ''
    SQL

    execute <<~SQL.squish
      INSERT INTO ai_tools_ai_intent_rules (account_id, name, description, keywords, is_active, created_at, updated_at)
      SELECT account_id, name, COALESCE(effective->>'description', column_description, ''),
             CASE WHEN jsonb_typeof(effective->'keywords') = 'array' THEN effective->'keywords' ELSE '[]'::jsonb END,
             is_active, now(), now()
      FROM (#{movable}) intents WHERE #{condition}
      ON CONFLICT (account_id, name) DO NOTHING
    SQL
    execute <<~SQL.squish
      DELETE FROM ai_tools_hub_configs WHERE id IN (SELECT id FROM (#{movable}) intents WHERE #{condition})
    SQL
  end

  def replace_clone_function(clone_rules:)
    rules_clone = if clone_rules
                    <<~SQL
                      INSERT INTO ai_tools_ai_intent_rules (account_id, name, description, keywords, is_active, created_at, updated_at)
                      SELECT NEW.id, name, description, keywords, is_active, now(), now()
                      FROM ai_tools_ai_intent_rules
                      WHERE account_id = 1
                      ON CONFLICT (account_id, name) DO NOTHING;
                    SQL
                  else
                    ''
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
            AND NOT (
              config_type = 'setting'
              AND name IN ('spokeAllowedHosts', 'openrouterApiKey', 'openrouterBaseUrl', 'package_limit')
            )
          ON CONFLICT (account_id, config_type, name) DO NOTHING;

          INSERT INTO ai_tools_spoke_configs (
            account_id, name, description, parameters, api_template, response_template,
            output_template, ai_data_request_instruction, ai_output_instruction,
            is_active, source, created_at, updated_at
          )
          SELECT NEW.id, name, description, parameters, api_template, response_template,
                 output_template, ai_data_request_instruction, ai_output_instruction,
                 is_active, 'manual', now(), now()
          FROM ai_tools_spoke_configs
          WHERE account_id = 1
            AND is_active IS NOT FALSE
            AND source = 'manual'
          ON CONFLICT (account_id, name) DO NOTHING;

          #{rules_clone}
        END IF;
        RETURN NEW;
      END
      $$ LANGUAGE plpgsql;
    SQL
  end
end
