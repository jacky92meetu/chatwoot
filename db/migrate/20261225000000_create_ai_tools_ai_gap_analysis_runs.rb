class CreateAiToolsAiGapAnalysisRuns < ActiveRecord::Migration[7.1]
  def up
    create_table :ai_tools_ai_gap_analysis_runs do |t|
      t.bigint :account_id, null: false
      t.bigint :query_id
      t.boolean :auto, null: false, default: false
      t.datetime :created_at, null: false
    end
    add_index :ai_tools_ai_gap_analysis_runs, %i[account_id created_at], name: 'index_ai_tools_ai_gap_analysis_runs_on_account_created'

    # Keep the current 24 hour window accurate for analyses queued before this table existed.
    execute <<~SQL.squish
      INSERT INTO ai_tools_ai_gap_analysis_runs (account_id, query_id, auto, created_at)
      SELECT account_id, id, COALESCE(fix_auto, false), fix_queued_at
      FROM ai_tools_ai_unanswered_queries
      WHERE fix_queued_at >= NOW() - INTERVAL '1 day'
    SQL
  end

  def down
    drop_table :ai_tools_ai_gap_analysis_runs
  end
end
