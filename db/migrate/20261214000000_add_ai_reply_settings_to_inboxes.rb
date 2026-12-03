class AddAiReplySettingsToInboxes < ActiveRecord::Migration[7.1]
  def change
    add_column :inboxes, :ai_reply_settings, :jsonb, null: false, default: {}
  end
end
