class AddReplyToN8nAiIntentRules < ActiveRecord::Migration[7.1]
  def change
    add_column :n8n_ai_intent_rules, :reply, :text
  end
end
