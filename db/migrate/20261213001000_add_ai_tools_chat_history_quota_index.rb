class AddAiToolsChatHistoryQuotaIndex < ActiveRecord::Migration[7.1]
  disable_ddl_transaction!

  def change
    add_index :ai_tools_chat_history, %i[account_id created_at],
              where: "role = 'assistant'",
              name: 'index_ai_tools_chat_history_on_assistant_created_at',
              algorithm: :concurrently
  end
end
