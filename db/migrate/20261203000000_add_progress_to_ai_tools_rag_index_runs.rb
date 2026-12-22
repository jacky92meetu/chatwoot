class AddProgressToAiToolsRagIndexRuns < ActiveRecord::Migration[7.1]
  COLUMNS = {
    stage: :string,
    pages_total: :integer,
    pages_done: :integer,
    pages_changed: :integer,
    pages_reused: :integer,
    chunks_embedded: :integer,
    chunks_reused: :integer,
    current_site: :text,
    current_page: :text,
    progress_at: :datetime
  }.freeze

  def up
    return unless table_exists?(:ai_tools_rag_index_runs)

    COLUMNS.each { |name, type| add_column :ai_tools_rag_index_runs, name, type, if_not_exists: true }
  end

  def down
    return unless table_exists?(:ai_tools_rag_index_runs)

    COLUMNS.each_key { |name| remove_column :ai_tools_rag_index_runs, name, if_exists: true }
  end
end
