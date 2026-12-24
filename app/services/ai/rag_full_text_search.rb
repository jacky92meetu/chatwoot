class Ai::RagFullTextSearch
  class << self
    def search(account_id:, question:, table:, sites: [], limit: 10)
      connection = ActiveRecord::Base.connection
      binds = { a: account_id, query: question.to_s, k: limit }
      site_sql = ''
      if sites.any?
        site_sql = " AND metadata->>'site' = ANY(string_to_array(:sites, ','))"
        binds[:sites] = sites.join(',')
      end
      sql = <<~SQL.squish
        SELECT "pageContent" AS content, metadata->>'source' AS source,
               ts_rank(to_tsvector('simple', coalesce("pageContent", '')), plainto_tsquery('simple', :query)) AS score
        FROM #{connection.quote_table_name(table)}
        WHERE account_id = :a#{site_sql}
          AND to_tsvector('simple', coalesce("pageContent", '')) @@ plainto_tsquery('simple', :query)
        ORDER BY score DESC, content ASC
        LIMIT :k
      SQL
      connection.select_all(ActiveRecord::Base.sanitize_sql_array([sql, binds])).to_a
    end
  end
end
