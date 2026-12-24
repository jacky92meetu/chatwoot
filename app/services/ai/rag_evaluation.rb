class Ai::RagEvaluation
  ANSWER_JUDGE = 'expected_answer_phrase_v1'.freeze
  DEFAULT_K = 5

  def initialize(account_id:, rank_constant: DEFAULT_K)
    @account_id = account_id
    @rank_constant = rank_constant
  end

  def run!
    cases = evaluation_cases
    run = create_run
    results = []
    total_cost = 0.to_d

    cases.each do |evaluation_case|
      result, cost = evaluate_case(evaluation_case)
      results << result
      total_cost += cost
    end

    complete_run!(run, results, cases.size, total_cost)
  rescue StandardError => e
    run&.update!(status: 'failed', finished_at: Time.current, metrics: { error: e.message })
    raise
  end

  private

  def evaluation_cases
    cases = AiToolsRagEvalCase.where(account_id: @account_id, is_active: true).order(:id)
    raise ArgumentError, "No enabled RAG evaluation cases for account #{@account_id}" if cases.empty?

    cases
  end

  def create_run
    AiToolsRagEvalRun.create!(
      account_id: @account_id,
      package_slug: AiTools::PackageCatalog.package_for(@account_id)&.slug || 'custom',
      status: 'running',
      started_at: Time.current
    )
  end

  def evaluate_case(evaluation_case)
    result, tracker = Ai::LlmCallTracker.track('rag_eval') do
      router = Ai::HubRouter.new(
        account_id: @account_id,
        conversation_id: "rag-eval-#{evaluation_case.id}",
        inbox_id: nil,
        question: evaluation_case.question,
        dry_run: true,
        skip_intent: true
      )
      router.evaluate_rag(evaluation_case.question)
    end
    [result_for(evaluation_case, result), tracker.cost]
  end

  def complete_run!(run, results, case_count, total_cost)
    run.update!(
      results: results,
      metrics: metrics_for(results, case_count, total_cost),
      status: 'completed',
      finished_at: Time.current
    )
    run
  end

  def result_for(evaluation_case, result)
    rows = result[:rows].first(@rank_constant)
    source_rank = rows.index { |row| source_matches?(row['source'], evaluation_case.expected_source) }
    {
      'case_id' => evaluation_case.id,
      'name' => evaluation_case.name,
      'question' => evaluation_case.question,
      'expected_source' => evaluation_case.expected_source,
      'retrieved_sources' => rows.pluck('source'),
      'source_rank' => source_rank && (source_rank + 1),
      'answer' => result[:answer],
      'expected_answer' => evaluation_case.expected_answer,
      'answer_pass' => answer_matches?(result[:answer], evaluation_case.expected_answer),
      'trace' => result[:trace]
    }
  end

  def metrics_for(results, case_count, total_cost)
    reciprocal_ranks = results.map { |result| result['source_rank'] ? 1.0 / result['source_rank'] : 0.0 }
    {
      'case_count' => case_count,
      'k' => @rank_constant,
      'hit_at_k' => results.count { |result| result['source_rank'] }.to_f / case_count,
      'mrr' => reciprocal_ranks.sum / case_count,
      'answer_pass_rate' => results.count { |result| result['answer_pass'] }.to_f / case_count,
      'answer_judge' => ANSWER_JUDGE,
      'total_cost_usd' => total_cost.to_f
    }
  end

  def source_matches?(actual, expected)
    return false if expected.blank?

    actual.to_s == expected.to_s || actual.to_s.include?(expected.to_s)
  end

  def answer_matches?(actual, expected)
    return false if expected.blank?

    actual.to_s.downcase.squish.include?(expected.to_s.downcase.squish)
  end
end
