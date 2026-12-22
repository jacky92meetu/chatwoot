class CleanupUnusedAiHubSettings < ActiveRecord::Migration[7.2]
  def up
    execute <<~SQL.squish
      UPDATE ai_tools_hub_configs
      SET value = jsonb_set(value, '{value}', (value -> 'value') - 'hybridSearch'),
          default_value = CASE
            WHEN jsonb_typeof(default_value -> 'value') = 'object'
              THEN jsonb_set(default_value, '{value}', (default_value -> 'value') - 'hybridSearch')
            ELSE default_value
          END
      WHERE config_type = 'setting'
        AND name = 'knowledge_gap_ai'
        AND (
          (jsonb_typeof(value -> 'value') = 'object' AND value -> 'value' ? 'hybridSearch')
          OR (jsonb_typeof(default_value -> 'value') = 'object' AND default_value -> 'value' ? 'hybridSearch')
        )
    SQL

    execute <<~SQL.squish
      UPDATE ai_tools_hub_configs
      SET value = value - 'embeddingSkipImage' - 'isBatch',
          default_value = default_value - 'embeddingSkipImage' - 'isBatch'
      WHERE config_type = 'rag_engine'
        AND (
          value ? 'embeddingSkipImage' OR value ? 'isBatch'
          OR default_value ? 'embeddingSkipImage' OR default_value ? 'isBatch'
        )
    SQL
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
