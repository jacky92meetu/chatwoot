class RenameN8nToAiTools < ActiveRecord::Migration[7.2]
  MAX_IDENTIFIER = 63

  def up
    rename_tables
    rename_columns
    rename_sequences
    rename_constraints
    rename_indexes
    replace_clone_function_and_trigger
    rename_remaining_triggers
    update_comments
    update_stored_values
  end

  def down
    raise ActiveRecord::IrreversibleMigration, 'Renaming n8n identifiers to ai_tools cannot be reversed safely'
  end

  private

  def conn
    connection
  end

  def quote_ident(name)
    conn.quote_column_name(name)
  end

  def new_identifier(name)
    name.to_s.gsub('n8n', 'ai_tools').first(MAX_IDENTIFIER)
  end

  def rename_tables
    tables = conn.select_values(<<~SQL)
      SELECT tablename
      FROM pg_tables
      WHERE schemaname = 'public' AND tablename LIKE 'n8n_%'
      ORDER BY tablename
    SQL
    tables.each do |old_name|
      new_name = new_identifier(old_name)
      execute "ALTER TABLE public.#{quote_ident(old_name)} RENAME TO #{quote_ident(new_name)}"
    end
  end

  def rename_columns
    return unless table_exists?(:ai_tools_rag_index_runs)

    if column_exists?(:ai_tools_rag_index_runs, :n8n_execution_id)
      execute 'ALTER TABLE public.ai_tools_rag_index_runs RENAME COLUMN n8n_execution_id TO ai_tools_execution_id'
    end
  end

  def rename_sequences
    sequences = conn.select_values(<<~SQL)
      SELECT sequencename
      FROM pg_sequences
      WHERE schemaname = 'public' AND sequencename LIKE '%n8n%'
      ORDER BY sequencename
    SQL
    sequences.each do |old_name|
      new_name = new_identifier(old_name)
      execute "ALTER SEQUENCE public.#{quote_ident(old_name)} RENAME TO #{quote_ident(new_name)}"
    end
  end

  def rename_constraints
    rows = conn.select_rows(<<~SQL)
      SELECT conname, conrelid::regclass::text
      FROM pg_constraint
      WHERE conname LIKE '%n8n%'
      ORDER BY conname
    SQL
    rows.each do |old_name, table_name|
      new_name = new_identifier(old_name)
      execute "ALTER TABLE #{table_name} RENAME CONSTRAINT #{quote_ident(old_name)} TO #{quote_ident(new_name)}"
    end
  end

  def rename_indexes
    indexes = conn.select_values(<<~SQL)
      SELECT indexname
      FROM pg_indexes
      WHERE schemaname = 'public' AND indexname LIKE '%n8n%'
      ORDER BY indexname
    SQL
    indexes.each do |old_name|
      new_name = new_identifier(old_name)
      execute "ALTER INDEX public.#{quote_ident(old_name)} RENAME TO #{quote_ident(new_name)}"
    end
  end

  def replace_clone_function_and_trigger
    return if table_exists?(:ai_tools_hub_configs) == false

    execute 'DROP TRIGGER IF EXISTS n8n_clone_hub_configs_on_account_insert ON accounts'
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

          INSERT INTO ai_tools_ai_intent_rules (account_id, name, description, keywords, is_active, created_at, updated_at)
          SELECT NEW.id, name, description, keywords, is_active, now(), now()
          FROM ai_tools_ai_intent_rules
          WHERE account_id = 1
          ON CONFLICT (account_id, name) DO NOTHING;
        END IF;
        RETURN NEW;
      END
      $$ LANGUAGE plpgsql;
    SQL
    execute 'DROP FUNCTION IF EXISTS n8n_clone_hub_configs_for_new_account()'

    trigger_exists = conn.select_value("SELECT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'ai_tools_clone_hub_configs_on_account_insert' AND NOT tgisinternal)")
    return if ActiveModel::Type::Boolean.new.cast(trigger_exists)

    execute <<~SQL
      CREATE TRIGGER ai_tools_clone_hub_configs_on_account_insert
      AFTER INSERT ON accounts
      FOR EACH ROW EXECUTE FUNCTION ai_tools_clone_hub_configs_for_new_account();
    SQL
  end

  def rename_remaining_triggers
    rows = conn.select_rows(<<~SQL)
      SELECT t.tgname, c.relname
      FROM pg_trigger t
      JOIN pg_class c ON c.oid = t.tgrelid
      JOIN pg_namespace n ON n.oid = c.relnamespace
      WHERE NOT t.tgisinternal
        AND n.nspname = 'public'
        AND t.tgname LIKE '%n8n%'
      ORDER BY t.tgname
    SQL
    rows.each do |old_name, table_name|
      new_name = new_identifier(old_name)
      execute "ALTER TRIGGER #{quote_ident(old_name)} ON public.#{quote_ident(table_name)} RENAME TO #{quote_ident(new_name)}"
    end
  end

  def update_comments
    if table_exists?(:ai_tools_hub_configs)
      execute "COMMENT ON TABLE public.ai_tools_hub_configs IS 'Database-managed configuration for the AiTools Hub Config workflow'"
    end
    return unless table_exists?(:ai_tools_tenant_routes)

    execute "COMMENT ON TABLE public.ai_tools_tenant_routes IS 'Per-account routing to credential-isolated AiTools subworkflows'"
  end

  def update_stored_values
    if table_exists?(:ai_tools_hub_configs)
      execute <<~SQL
        UPDATE ai_tools_hub_configs
        SET value = replace(value::text, 'n8n', 'ai_tools')::jsonb
        WHERE value IS NOT NULL AND value::text LIKE '%n8n%'
      SQL
      execute <<~SQL
        UPDATE ai_tools_hub_configs
        SET default_value = replace(default_value::text, 'n8n', 'ai_tools')::jsonb
        WHERE default_value::text LIKE '%n8n%'
      SQL
    end

    if table_exists?(:ai_tools_ai_unanswered_queries)
      execute "UPDATE ai_tools_ai_unanswered_queries SET source = 'ai_tools-rag' WHERE source = 'n8n-rag'"
      execute <<~SQL
        UPDATE ai_tools_ai_unanswered_queries
        SET rag_sources = replace(rag_sources::text, 'n8n', 'ai_tools')::jsonb
        WHERE rag_sources::text LIKE '%n8n%'
      SQL
      execute <<~SQL
        UPDATE ai_tools_ai_unanswered_queries
        SET ai_analysis = replace(ai_analysis::text, 'n8n', 'ai_tools')::jsonb
        WHERE ai_analysis::text LIKE '%n8n%'
      SQL
    end

    if table_exists?(:ai_tools_rag_index_runs)
      execute <<~SQL
        UPDATE ai_tools_rag_index_runs
        SET error = replace(replace(error, 'N8n::', 'AiTools::'), 'n8n', 'ai_tools')
        WHERE error LIKE '%n8n%' OR error LIKE '%N8n%'
      SQL
    end

    return unless table_exists?(:ai_tools_ai_llm_usages)

    execute "UPDATE ai_tools_ai_llm_usages SET source = 'ai_tools-rag' WHERE source = 'n8n-rag'"
  end
end
