class CreateWhatsappConnections < ActiveRecord::Migration[7.1]
  def change
    create_table :whatsapp_connections do |t|
      t.bigint :account_id, null: false
      t.bigint :inbox_id
      t.string :inbox_name
      t.string :inbox_identifier
      t.string :external_id, null: false
      t.string :phone_number
      t.string :status, null: false, default: 'created'
      t.jsonb :metadata, null: false, default: {}
      t.timestamps
    end

    add_index :whatsapp_connections, :account_id
    add_index :whatsapp_connections, :inbox_id, unique: true
    add_index :whatsapp_connections, :external_id, unique: true
  end
end
