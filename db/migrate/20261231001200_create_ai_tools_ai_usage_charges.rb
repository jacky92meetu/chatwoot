class CreateAiToolsAiUsageCharges < ActiveRecord::Migration[7.1]
  def change
    create_table :ai_tools_ai_usage_charges do |t|
      t.bigint :account_id, null: false
      t.string :reason, null: false
      t.integer :credits, null: false, default: 0
      t.string :reference_type
      t.bigint :reference_id
      t.datetime :created_at, null: false
    end
    add_index :ai_tools_ai_usage_charges, %i[account_id created_at], name: 'index_ai_tools_ai_usage_charges_on_account_created'
    add_index :ai_tools_ai_usage_charges, %i[account_id reference_type reference_id],
              unique: true, where: '(reference_id IS NOT NULL)',
              name: 'index_ai_tools_ai_usage_charges_on_reference'
  end
end
