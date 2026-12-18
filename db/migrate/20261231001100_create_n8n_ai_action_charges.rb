class CreateN8nAiActionCharges < ActiveRecord::Migration[7.1]
  def change
    create_table :n8n_ai_action_charges do |t|
      t.bigint :account_id, null: false
      t.string :action, null: false
      t.integer :credits, null: false, default: 0
      t.string :mode, null: false, default: 'cycle'
      t.string :reference_type
      t.bigint :reference_id
      t.datetime :created_at, null: false
    end
    add_index :n8n_ai_action_charges, %i[account_id created_at], name: 'index_n8n_ai_action_charges_on_account_created'
    add_index :n8n_ai_action_charges, %i[account_id action created_at], name: 'index_n8n_ai_action_charges_on_account_action_created'
  end
end
