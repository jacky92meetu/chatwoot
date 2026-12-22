class DisableLegacyAiToolsAgentBotWebhook < ActiveRecord::Migration[7.1]
  def up
    # The AI hub now processes messages in-process (AiReplyListener); stop the global
    # AgentBot from double-posting to the retired ai_tools webhook.
    AgentBot.where("outgoing_url LIKE '%ai_tools:5678%'").update_all(outgoing_url: nil)
  end

  def down
    # Intentional no-op: the ai_tools webhook URL is gone and must not be restored automatically.
  end
end
