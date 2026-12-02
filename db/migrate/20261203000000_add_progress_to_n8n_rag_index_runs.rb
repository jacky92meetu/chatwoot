class AddProgressToN8nRagIndexRuns < ActiveRecord::Migration[7.1]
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
    return unless table_exists?(:n8n_rag_index_runs)

    COLUMNS.each { |name, type| add_column :n8n_rag_index_runs, name, type, if_not_exists: true }
  end

  def down
    return unless table_exists?(:n8n_rag_index_runs)

    COLUMNS.each_key { |name| remove_column :n8n_rag_index_runs, name, if_exists: true }
  end
end
