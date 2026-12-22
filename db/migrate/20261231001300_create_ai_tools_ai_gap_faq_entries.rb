class CreateAiToolsAiGapFaqEntries < ActiveRecord::Migration[7.2]
  def change
    create_table :ai_tools_ai_gap_faq_entries do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.bigint :query_id
      t.bigint :conversation_id
      t.bigint :created_by_id
      t.text :question, null: false
      t.text :answer, null: false
      t.string :question_normalized, null: false
      t.string :origin, null: false, default: 'ai'
      t.boolean :auto_approved, null: false, default: false
      t.timestamps
    end
    add_index :ai_tools_ai_gap_faq_entries, %i[account_id question_normalized], name: 'index_ai_tools_ai_gap_faq_entries_on_account_question'
    add_index :ai_tools_ai_gap_faq_entries, :query_id
    add_column :ai_tools_ai_unanswered_queries, :fix_auto_approved, :boolean, null: false, default: false
    add_column :ai_tools_ai_unanswered_queries, :agent_reply_signature, :string
  end
end
