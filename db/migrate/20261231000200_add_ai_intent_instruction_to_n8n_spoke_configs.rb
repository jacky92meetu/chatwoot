class AddAiIntentInstructionToN8nSpokeConfigs < ActiveRecord::Migration[7.1]
  def up
    add_column :n8n_spoke_configs, :ai_intent_instruction, :text

    # Keep the intent that existing APIs are already using after the upgrade.
    execute <<~SQL.squish
      UPDATE n8n_spoke_configs
      SET ai_intent_instruction = description
      WHERE ai_intent_instruction IS NULL
    SQL
  end

  def down
    remove_column :n8n_spoke_configs, :ai_intent_instruction
  end
end
