class CreateAiToolsAiLlmUsages < ActiveRecord::Migration[7.1]
  def change
    create_table :ai_tools_ai_llm_usages do |t|
      t.bigint :account_id
      t.string :role
      t.string :kind, null: false, default: 'chat'
      t.string :model
      t.bigint :input_tokens, null: false, default: 0
      t.bigint :output_tokens, null: false, default: 0
      t.bigint :cached_tokens, null: false, default: 0
      t.bigint :reasoning_tokens, null: false, default: 0
      t.decimal :cost_usd, precision: 12, scale: 8
      t.datetime :created_at, null: false
    end
    add_index :ai_tools_ai_llm_usages, %i[account_id created_at], name: 'index_ai_tools_ai_llm_usages_on_account_created'
  end
end
