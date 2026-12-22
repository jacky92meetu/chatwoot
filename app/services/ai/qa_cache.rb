# Direct access to the per-account `ai_tools_qa_cache` table that stores cached AI answers.
class Ai::QaCache
  def self.stats(account_id)
    row = connection.select_one(
      "SELECT COUNT(*) AS entries, COALESCE(SUM(pg_column_size(c.*)), 0) AS bytes FROM ai_tools_qa_cache c WHERE account_id = #{account_id.to_i}"
    )
    { entries: row['entries'].to_i, size_bytes: row['bytes'].to_i }
  end

  def self.clear!(account_id)
    connection.delete("DELETE FROM ai_tools_qa_cache WHERE account_id = #{account_id.to_i}")
  end

  def self.connection
    ActiveRecord::Base.connection
  end
end
