class CreateWhatsappConnectionEvents < ActiveRecord::Migration[7.1]
  def change
    create_table :whatsapp_connection_events do |t|
      t.bigint :account_id, null: false
      t.bigint :inbox_id, null: false
      t.bigint :whatsapp_connection_id
      t.string :event, null: false
      t.string :status

      t.timestamps
    end

    add_index :whatsapp_connection_events, [:account_id, :created_at]
    add_index :whatsapp_connection_events, [:inbox_id, :created_at]
    add_index :whatsapp_connection_events, [:whatsapp_connection_id, :created_at]
  end
end
