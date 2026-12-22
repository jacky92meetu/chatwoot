class AddAiIntentInstructionToAiToolsSpokeConfigs < ActiveRecord::Migration[7.1]
  def up
    add_column :ai_tools_spoke_configs, :ai_intent_instruction, :text

    # Keep the intent that existing APIs are already using after the upgrade.
    execute <<~SQL.squish
      UPDATE ai_tools_spoke_configs
      SET ai_intent_instruction = description
      WHERE ai_intent_instruction IS NULL
    SQL
  end

  def down
    remove_column :ai_tools_spoke_configs, :ai_intent_instruction
  end
end
