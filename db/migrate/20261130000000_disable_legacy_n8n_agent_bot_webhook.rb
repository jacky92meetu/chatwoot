class DisableLegacyN8nAgentBotWebhook < ActiveRecord::Migration[7.1]
  def up
    # The AI hub now processes messages in-process (AiReplyListener); stop the global
    # AgentBot from double-posting to the retired n8n webhook.
    AgentBot.where("outgoing_url LIKE '%n8n:5678%'").update_all(outgoing_url: nil)
  end

  def down
    # Intentional no-op: the n8n webhook URL is gone and must not be restored automatically.
  end
end
