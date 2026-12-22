class CreateAiToolsAiUnansweredQueries < ActiveRecord::Migration[7.1]
  def up
    create_queries_table
    add_queries_indexes
  end

  def down
    drop_table :ai_tools_ai_unanswered_queries
  end

  private

  def create_queries_table
    create_table :ai_tools_ai_unanswered_queries do |table|
      add_query_identity_columns(table)
      add_query_analysis_columns(table)
      table.timestamps
    end
  end

  def add_query_identity_columns(table)
    table.bigint :account_id, null: false
    table.bigint :conversation_id
    table.bigint :inbox_id
    table.bigint :source_message_id
    table.text :question, null: false
    table.text :question_normalized, null: false
    table.string :reason, null: false
  end

  def add_query_analysis_columns(table)
    table.string :outcome
    table.string :intent
    table.string :route
    table.string :source
    table.string :model
    table.integer :attempts
    table.integer :context_count
    table.jsonb :rag_sources, null: false, default: []
    table.boolean :handoff_requested, null: false, default: false
    table.string :status, null: false, default: 'open'
    table.datetime :resolved_at
    table.bigint :resolved_by_id
  end

  def add_queries_indexes
    add_index :ai_tools_ai_unanswered_queries, %i[account_id created_at],
              name: 'index_ai_tools_ai_unanswered_on_account_created'
    add_index :ai_tools_ai_unanswered_queries, %i[account_id status created_at],
              name: 'index_ai_tools_ai_unanswered_on_account_status'
    add_index :ai_tools_ai_unanswered_queries, %i[account_id reason],
              name: 'index_ai_tools_ai_unanswered_on_account_reason'
    add_index :ai_tools_ai_unanswered_queries, %i[account_id question_normalized],
              name: 'index_ai_tools_ai_unanswered_on_account_question'
    add_index :ai_tools_ai_unanswered_queries, %i[account_id source_message_id], unique: true,
                                                                            where: 'source_message_id IS NOT NULL',
                                                                            name: 'index_ai_tools_ai_unanswered_on_source_message'
    add_foreign_key :ai_tools_ai_unanswered_queries, :accounts, on_delete: :cascade
  end
end
