# Lexical (keyword) lookup over the account's indexed chunks. It complements vector
# search for gap analysis and, when enabled, for live retrieval, so exact names,
# codes and numbers are found even when their embeddings rank low.
module Ai
  module KeywordSearch
    STOPWORDS = %w[
      the and for are but not you your with this that from have has was were what when where which who how why can
      could would should will does did about into than then them they their there here our out any all get got
      please tell want need know let may might also just very much many some more most
    ].freeze
    CJK_RUN = /[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]{2,}/
    WORD = /[\p{L}\p{N}][\p{L}\p{N}'-]{2,}/
    MAX_TERMS = 8

    module_function

    def terms(text, limit: MAX_TERMS)
      source = text.to_s.downcase.gsub(/<[a-z_]+_\d+>/, ' ')
      bigrams = source.scan(CJK_RUN).flat_map { |run| (0..run.length - 2).map { |i| run[i, 2] } }
      words = source.gsub(CJK_RUN, ' ').scan(WORD).map { |w| w.delete_prefix("'").delete_suffix("'") }
      words = words.reject { |w| STOPWORDS.include?(w) || w.length < 3 }.uniq.sort_by { |w| -w.length }
      (words.first(limit) + bigrams.uniq).first(limit)
    end

    # Returns rows with 'content', 'source' and 'score' (number of distinct terms matched).
    # Definition-style matches such as "MWD (Modified Wombaroo Diet)" rank ahead of
    # generic mentions when terms are tied, and ordering is deterministic.
    def search(account_id:, question:, table:, sites: [], limit: 4)
      keys = terms(question)
      return [] if keys.empty?

      connection = ActiveRecord::Base.connection
      score_sql = keys.each_index.map { |i| "(CASE WHEN \"pageContent\" ILIKE :t#{i} THEN 1 ELSE 0 END)" }.join(' + ')
      definition_sql = keys.each_with_index.map do |term, i|
        patterns = definition_patterns(term)
        pattern_sql = patterns.each_index.map { |j| "\"pageContent\" ILIKE :d#{i}_#{j}" }.join(' OR ')
        "(CASE WHEN #{pattern_sql} THEN 1 ELSE 0 END)"
      end.join(' + ')
      binds = {}
      keys.each_with_index do |term, i|
        binds[:"t#{i}"] = "%#{escape_like(term)}%"
        definition_patterns(term).each_with_index { |pattern, j| binds[:"d#{i}_#{j}"] = pattern }
      end
      binds.merge!(a: account_id, min: [(keys.size / 2.0).ceil, 1].max, k: limit)
      site_sql = ''
      if sites.any?
        site_sql = " AND metadata->>'site' = ANY(string_to_array(:sites, ','))"
        binds[:sites] = sites.join(',')
      end
      sql = "SELECT content, source, score FROM (SELECT \"pageContent\" AS content, metadata->>'source' AS source, " \
            "(#{score_sql}) AS score, (#{definition_sql}) AS definition_score " \
            "FROM #{connection.quote_table_name(table)} WHERE account_id = :a#{site_sql}) s " \
            'WHERE score >= :min ORDER BY score DESC, definition_score DESC, length(content) ASC, content ASC LIMIT :k'
      connection.select_all(ActiveRecord::Base.sanitize_sql_array([sql, binds])).to_a
    end

    def definition_patterns(term)
      escaped = escape_like(term)
      [
        "%#{escaped} (%",
        "%#{escaped} stands for%",
        "%#{escaped} means%",
        "%#{escaped} is short for%",
        "%#{escaped} refers to%",
        "%stands for #{escaped}%",
        "%means #{escaped}%"
      ]
    end

    def escape_like(term)
      term.gsub(/[\\%_]/) { |char| "\\#{char}" }
    end
  end
end
