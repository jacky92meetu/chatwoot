class Ai::RagReciprocalRankFusion
  class << self
    def combine(vector_rows:, full_text_rows:, keyword_rows:, rank_constant:)
      scores = {}
      [vector_rows, full_text_rows, keyword_rows].each do |rows|
        accumulate(scores, rows, rank_constant)
      end
      scores.values.sort_by { |row| [(-row['rrf_score']), row['content'], row['source'].to_s] }
    end

    def accumulate(scores, rows, rank_constant)
      Array(rows).each_with_index do |row, index|
        content = row['content'].to_s
        next if content.blank?

        key = [row['source'].to_s, content]
        fused = scores[key] ||= row.dup
        fused['rrf_score'] = fused.fetch('rrf_score', 0.0) + (1.0 / (rank_constant.to_i + index + 1))
      end
    end
  end
end
