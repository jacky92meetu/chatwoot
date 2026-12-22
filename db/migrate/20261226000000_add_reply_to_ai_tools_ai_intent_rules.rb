class AddReplyToAiToolsAiIntentRules < ActiveRecord::Migration[7.1]
  def change
    add_column :ai_tools_ai_intent_rules, :reply, :text
  end
end
