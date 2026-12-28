# Finds already-embedded open questions with similar meaning; it never merges or changes gap records.
class Ai::GapClusterer
  SIMILARITY_THRESHOLD = 0.83
  MAX_CANDIDATES = 200
  MAX_RESULTS = 3

  def initialize(account_id)
    @account_id = account_id
  end

  def similar_to(record)
    similar_for([record]).fetch(record.id, [])
  end

  def similar_for(records)
    signatures = records.filter_map(&:question_embedding_signature).uniq
    return records.to_h { |record| [record.id, []] } if signatures.empty?

    candidates = candidates_for(signatures).group_by(&:last)

    records.to_h do |record|
      [record.id, matches_for(record, candidates)]
    end
  end

  private

  def candidates_for(signatures)
    candidates = AiToolsAiUnansweredQuery.where(
      account_id: @account_id, status: 'open', question_embedding_signature: signatures
    )
    candidates = candidates.where.not(question_embedding: nil).select(
      :id, :question, :question_embedding, :question_embedding_signature,
      Arel.sql(
        'ROW_NUMBER() OVER (PARTITION BY question_embedding_signature ' \
        'ORDER BY created_at DESC, id DESC) AS candidate_rank'
      )
    )

    AiToolsAiUnansweredQuery.from("(#{candidates.to_sql}) AS gap_candidates")
                            .where('candidate_rank <= ?', MAX_CANDIDATES)
                            .pluck(
                              Arel.sql('id'), Arel.sql('question'), Arel.sql('question_embedding'),
                              Arel.sql('question_embedding_signature')
                            )
  end

  def matches_for(record, candidates)
    target = numeric_vector(record.question_embedding)
    return [] if target.empty? || record.status != 'open'

    matches = Array(candidates[record.question_embedding_signature]).filter_map do |id, question, raw_vector, _signature|
      next if id == record.id

      score = cosine_similarity(target, numeric_vector(raw_vector))
      next if score < SIMILARITY_THRESHOLD

      { 'id' => id, 'question' => question, 'similarity' => score.round(4) }
    end
    matches.sort_by { |match| -match['similarity'] }.first(MAX_RESULTS)
  end

  def numeric_vector(value)
    vector = Array(value).map { |component| Float(component) }
    vector.all?(&:finite?) ? vector : []
  rescue ArgumentError, TypeError
    []
  end

  def cosine_similarity(left, right)
    return 0.0 unless comparable_vectors?(left, right)

    magnitude = vector_magnitude(left) * vector_magnitude(right)
    return 0.0 if magnitude.zero?

    left.zip(right).sum { |a, b| a * b } / magnitude
  end

  def comparable_vectors?(left, right)
    !left.empty? && left.length == right.length
  end

  def vector_magnitude(vector)
    Math.sqrt(vector.sum { |value| value * value })
  end
end
