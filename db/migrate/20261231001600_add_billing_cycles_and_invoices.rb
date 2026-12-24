class AddBillingCyclesAndInvoices < ActiveRecord::Migration[7.2]
  CYCLE_TABLES = %i[
    ai_tools_ai_llm_usages ai_tools_ai_usage_charges ai_tools_ai_action_charges
    ai_tools_rag_reindex_usages ai_tools_rag_embedding_buckets ai_tools_chat_history
    ai_tools_ai_playground_runs ai_tools_ai_unanswered_queries ai_tools_ai_package_renewals
  ].freeze

  def up
    add_column :ai_tools_ai_usage_periods, :status, :string, null: false, default: 'closed'
    add_index :ai_tools_ai_usage_periods, :account_id, unique: true, where: "status = 'active'",
                                                           name: 'index_ai_tools_ai_usage_periods_one_active'

    create_invoices
    create_payments
    add_cycle_references
    backfill_cycle_ids
  end

  def down
    drop_table :ai_tools_ai_payments
    drop_table :ai_tools_ai_invoices
    CYCLE_TABLES.each { |table| remove_reference table, :cycle, foreign_key: { to_table: :ai_tools_ai_usage_periods }, index: true }
    remove_index :ai_tools_ai_usage_periods, name: 'index_ai_tools_ai_usage_periods_one_active'
    remove_column :ai_tools_ai_usage_periods, :status
  end

  private

  def create_invoices
    create_table :ai_tools_ai_invoices do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      t.bigint :cycle_id
      t.string :invoice_number, null: false
      t.string :status, null: false, default: 'issued'
      t.string :currency, null: false, default: 'USD'
      t.string :account_name
      t.string :billing_email
      t.string :package_name
      t.jsonb :package_snapshot, null: false, default: {}
      t.jsonb :line_items, null: false, default: []
      t.decimal :subtotal, precision: 12, scale: 2, null: false, default: 0
      t.decimal :tax_amount, precision: 12, scale: 2, null: false, default: 0
      t.decimal :total, precision: 12, scale: 2, null: false, default: 0
      t.decimal :amount_paid, precision: 12, scale: 2, null: false, default: 0
      t.datetime :period_start
      t.datetime :period_end
      t.date :issued_on
      t.date :due_on
      t.datetime :paid_at
      t.datetime :emailed_at
      t.text :notes
      t.bigint :created_by_id
      t.timestamps
    end
    add_index :ai_tools_ai_invoices, :invoice_number, unique: true
    add_index :ai_tools_ai_invoices, :cycle_id
    add_index :ai_tools_ai_invoices, :status
  end

  def create_payments
    create_table :ai_tools_ai_payments do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      t.references :invoice, foreign_key: { to_table: :ai_tools_ai_invoices, on_delete: :nullify }
      t.bigint :cycle_id
      t.string :payment_type, null: false, default: 'manual'
      t.decimal :amount, precision: 12, scale: 2, null: false, default: 0
      t.string :currency, null: false, default: 'USD'
      t.string :method, null: false, default: 'manual'
      t.string :reference
      t.string :status, null: false, default: 'completed'
      t.datetime :paid_at
      t.bigint :recorded_by_id
      t.text :notes
      t.timestamps
    end
    add_index :ai_tools_ai_payments, :cycle_id
    add_index :ai_tools_ai_payments, :payment_type
    add_index :ai_tools_ai_payments, :status
  end

  def add_cycle_references
    CYCLE_TABLES.each do |table|
      add_reference table, :cycle, type: :bigint, null: true, index: true,
                                      foreign_key: { to_table: :ai_tools_ai_usage_periods, on_delete: :nullify }
    end
    add_foreign_key :ai_tools_ai_invoices, :ai_tools_ai_usage_periods, column: :cycle_id, on_delete: :nullify
    add_foreign_key :ai_tools_ai_payments, :ai_tools_ai_usage_periods, column: :cycle_id, on_delete: :nullify
  end

  def backfill_cycle_ids
    timestamp_tables = {
      'ai_tools_ai_llm_usages' => 'created_at',
      'ai_tools_ai_usage_charges' => 'created_at',
      'ai_tools_ai_action_charges' => 'created_at',
      'ai_tools_chat_history' => 'created_at',
      'ai_tools_ai_playground_runs' => 'created_at',
      'ai_tools_ai_unanswered_queries' => "COALESCE(target.analysed_at, target.created_at)",
      'ai_tools_ai_package_renewals' => 'renewed_at'
    }
    timestamp_tables.each do |table, timestamp|
      time_expr = timestamp.start_with?('COALESCE') ? timestamp : "target.#{timestamp}"
      execute <<~SQL
        UPDATE #{table} target
        SET cycle_id = period.id
        FROM ai_tools_ai_usage_periods period
        WHERE period.account_id = target.account_id
          AND #{time_expr} >= period.period_start
          AND #{time_expr} < period.period_end
          AND target.cycle_id IS NULL
      SQL
    end
    %w[ai_tools_rag_reindex_usages ai_tools_rag_embedding_buckets].each do |table|
      execute <<~SQL
        UPDATE #{table} target
        SET cycle_id = period.id
        FROM ai_tools_ai_usage_periods period
        WHERE period.account_id = target.account_id
          AND target.period_start = period.period_start
          AND target.cycle_id IS NULL
      SQL
    end
    execute <<~SQL
      UPDATE ai_tools_ai_invoices SET cycle_id = payments.cycle_id
      FROM ai_tools_ai_payments payments
      WHERE payments.invoice_id = ai_tools_ai_invoices.id AND ai_tools_ai_invoices.cycle_id IS NULL
    SQL
  end
end
