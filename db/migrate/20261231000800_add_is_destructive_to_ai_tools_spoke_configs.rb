class AddIsDestructiveToAiToolsSpokeConfigs < ActiveRecord::Migration[7.1]
  def up
    add_column :ai_tools_spoke_configs, :is_destructive, :boolean, default: false, null: false

    execute <<~SQL
      UPDATE ai_tools_spoke_configs
      SET is_destructive = TRUE
      WHERE api_template ~* '(^|[[:space:]])(-X|--request)[[:space:]]+[''"]?DELETE[''"]?([[:space:]]|$)'
    SQL
  end

  def down
    remove_column :ai_tools_spoke_configs, :is_destructive
  end
end
