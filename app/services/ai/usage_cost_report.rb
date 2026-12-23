# Superadmin report: per-account AI usage, provider cost and credits for one calendar month.
# Reply-path LLM cost comes from ai_tools_ai_llm_usages (recorded since that table shipped); RAG
# embedding and gap analysis cost come from the tables that already stored them, so older months stay complete.
module Ai
  class UsageCostReport
    SEPARATE_ROLES = %w[embedding gap vision].freeze
    ACTION_ACTIONS = %w[spoke_describe reply_suggestion gap_suggest gap_approve gap_faq_test gap_draft_test playground].freeze
    Row = Struct.new(:account_id, :account_name, :replies, :credits, :llm_calls, :input_tokens, :output_tokens,
                     :reply_cost, :rag_cost, :gap_cost, :gap_test_cost, :vision_cost, :roles, :package_credits, :package_unlimited,
                     :playground_cost, :playground_runs, :playground_limit, :days_in_month,
                     :peak_rate, :peak_run_cost, :low_rate, :low_run_cost, :spoke_cost, :spoke_runs, :spoke_models, :spoke_limit, :spoke_peak_cost, :spoke_low_cost,
                     :action_credits, :gap_fix_credits, :feature_usage, :rerank_cost, :reply_suggestion_cost, keyword_init: true) do
      def action_credits_for(action)
        action_credits.to_h[action.to_s].to_i
      end

      def action_credits_total
        action_credits.to_h.values.sum(&:to_i)
      end

      def playground_credits
        action_credits_for('playground')
      end

      def spoke_credits
        action_credits_for('spoke_describe')
      end

      def gap_suggest_credits
        action_credits_for('gap_suggest')
      end

      def gap_approve_credits
        logged = action_credits_for('gap_approve')
        logged.positive? ? logged : gap_fix_credits.to_i
      end

      def gap_test_credits
        action_credits_for('gap_faq_test') + action_credits_for('gap_draft_test')
      end

      def reply_suggestion_credits
        action_credits_for('reply_suggestion')
      end

      def other_action_credits
        known = action_credits_for('spoke_describe') + action_credits_for('reply_suggestion') + action_credits_for('gap_suggest') + action_credits_for('gap_approve') +
                gap_test_credits + action_credits_for('playground')
        [action_credits_total - known, 0].max
      end

      # Costs covered by package credits. Playground and spoke cost is included only when those actions charged credits.
      def credit_cost
        reply_cost.to_f + rerank_cost.to_f + rag_cost.to_f + gap_cost.to_f + gap_test_cost.to_f + vision_cost.to_f +
          (playground_credits.positive? ? playground_cost.to_f : 0) +
          (spoke_credits.positive? ? spoke_cost.to_f : 0) +
          (reply_suggestion_credits.positive? ? reply_suggestion_cost.to_f : 0)
      end

      def total_cost
        credit_cost + (playground_credits.positive? ? 0 : playground_cost.to_f) +
          (spoke_credits.positive? ? 0 : spoke_cost.to_f) +
          (reply_suggestion_credits.positive? ? 0 : reply_suggestion_cost.to_f)
      end

      def cost_per_credit
        credits.to_i.positive? ? credit_cost / credits : nil
      end

      # Cost per credit seen on the cheapest / average / most expensive day of the month.
      # Credits charged on days without cost records can pull the monthly average outside the daily range, so clamp it.
      def max_cost_per_credit
        [peak_rate, cost_per_credit].compact.max
      end

      def min_cost_per_credit
        [low_rate, cost_per_credit].compact.min
      end

      def rate_for(scenario)
        { min: min_cost_per_credit, avg: cost_per_credit, max: max_cost_per_credit }[scenario]
      end

      # Credit-charged cost if the whole package were consumed at the chosen daily cost per credit.
      def package_credit_cost(scenario = :max)
        rate = rate_for(scenario)
        return nil if package_unlimited || package_credits.nil? || rate.nil?

        package_credits * rate
      end

      # Playground replies are not charged credits: the daily limit caps them, so project a full month of it
      # at the cheapest / average / most expensive playground reply. Without a limit only the actual cost is known.
      def playground_package_cost(scenario = :max)
        return 0.to_f if playground_credits.positive?

        limit = playground_limit.to_i
        return playground_cost.to_f unless limit.positive? && playground_runs.to_i.positive?

        average = playground_cost.to_f / playground_runs
        per_run = { min: low_run_cost, avg: average, max: peak_run_cost }[scenario].to_f
        per_run = average unless per_run.positive?
        [limit * days_in_month.to_i * per_run, playground_cost.to_f].max
      end

      # Same idea as the playground: with a daily cap the worst case is every allowed use, every day.
      def spoke_package_cost(scenario = :max)
        return 0.to_f if spoke_credits.positive?

        limit = spoke_limit.to_i
        return spoke_cost.to_f unless limit.positive? && spoke_runs.to_i.positive?

        average = spoke_cost.to_f / spoke_runs
        per_run = { min: spoke_low_cost, avg: average, max: spoke_peak_cost }[scenario].to_f
        per_run = average unless per_run.positive?
        [limit * days_in_month.to_i * per_run, spoke_cost.to_f].max
      end

      def package_total_cost(scenario = :max)
        credit_part = package_credit_cost(scenario)
        credit_part && (credit_part + playground_package_cost(scenario) + spoke_package_cost(scenario))
      end

      # Revenue and margin if the whole package is consumed; nil when the package size or cost is unknown.
      def revenue(price)
        package_credits && !package_unlimited ? price.to_f : nil
      end

      def margin(price, scenario = :max)
        rev = revenue(price)
        cost = package_total_cost(scenario)
        rev && cost ? rev - cost : nil
      end
    end

    attr_reader :month_start, :month_end

    def initialize(month: nil)
      @month_start = parse_month(month)
      @month_end = @month_start.next_month
    end

    def rows
      @rows ||= names.map do |id, name|
        roles = role_costs[id] || {}
        credits = credits_for(id)
        pkg_credits, unlimited = package_size(id, credits)
        Row.new(account_id: id, account_name: name, replies: replies[id].to_i, credits: credits,
                llm_calls: llm[id]&.dig(:calls).to_i, input_tokens: llm[id]&.dig(:input).to_i,
                output_tokens: llm[id]&.dig(:output).to_i, reply_cost: roles.except('rerank').values.sum,
                rerank_cost: roles['rerank'].to_f,
                rag_cost: rag_cost[id].to_f, gap_cost: gap_cost[id].to_f, gap_test_cost: gap_test_cost[id].to_f,
                reply_suggestion_cost: reply_suggestion_cost[id].to_f,
                vision_cost: vision_cost[id].to_f, action_credits: action_credits[id] || {},
                gap_fix_credits: gap_fix_credits[id].to_i, roles: roles,
                package_credits: pkg_credits, package_unlimited: unlimited,
                playground_cost: playground[id]&.dig(:cost).to_f, playground_runs: playground[id]&.dig(:runs).to_i,
                playground_limit: Ai::PlaygroundLimit.max_per_day(id), days_in_month: days_in_month,
                peak_rate: rate_range(id)&.last, low_rate: rate_range(id)&.first,
                peak_run_cost: playground[id]&.dig(:peak).to_f, low_run_cost: playground[id]&.dig(:low).to_f,
                spoke_cost: spoke[id]&.dig(:cost).to_f, spoke_runs: spoke[id]&.dig(:runs).to_i, spoke_models: spoke[id]&.dig(:models) || [],
                spoke_limit: Ai::SpokeDescribeFeature.max_per_day(id),
                spoke_peak_cost: spoke[id]&.dig(:peak).to_f, spoke_low_cost: spoke[id]&.dig(:low).to_f,
                feature_usage: feature_usage[id] || {})
      end.select { |r| active?(r) }.sort_by { |r| -r.total_cost }
    end

    def totals
      @totals ||= Row.new(account_id: nil, account_name: 'Total', replies: rows.sum(&:replies), credits: rows.sum(&:credits),
                          llm_calls: rows.sum(&:llm_calls), input_tokens: rows.sum(&:input_tokens),
                          output_tokens: rows.sum(&:output_tokens), reply_cost: rows.sum(&:reply_cost),
                          rerank_cost: rows.sum(&:rerank_cost),
                          rag_cost: rows.sum(&:rag_cost), gap_cost: rows.sum(&:gap_cost), gap_test_cost: rows.sum(&:gap_test_cost),
                          reply_suggestion_cost: rows.sum(&:reply_suggestion_cost),
                          vision_cost: rows.sum(&:vision_cost), gap_fix_credits: rows.sum(&:gap_fix_credits),
                          action_credits: rows.each_with_object(Hash.new(0)) { |row, h| row.action_credits.to_h.each { |k, v| h[k] += v.to_i } },
                          package_credits: nil, package_unlimited: false,
                          playground_cost: rows.sum(&:playground_cost), playground_runs: rows.sum(&:playground_runs),
                          playground_limit: nil, days_in_month: days_in_month,
                          peak_run_cost: rows.map { |r| r.peak_run_cost.to_f }.max.to_f, spoke_peak_cost: rows.map { |r| r.spoke_peak_cost.to_f }.max.to_f,
                          spoke_cost: rows.sum(&:spoke_cost), spoke_runs: rows.sum(&:spoke_runs),
                          spoke_models: rows.flat_map(&:spoke_models).uniq,
                          roles: rows.flat_map { |r| r.roles.to_a }.each_with_object(Hash.new(0)) { |(k, v), h| h[k] += v },
                          feature_usage: rows.each_with_object({}) do |row, totals|
                            row.feature_usage.to_h.each do |feature, data|
                              bucket = (totals[feature] ||= { 'input' => 0, 'output' => 0, 'count' => 0 })
                              bucket['input'] += data['input'].to_i
                              bucket['output'] += data['output'].to_i
                              bucket['count'] += data['count'].to_i
                            end
                          end)
    end

    def package_total_sum(scenario = :max)
      rows.filter_map { |r| r.package_total_cost(scenario) }.sum
    end

    def package_revenue_sum(price)
      rows.select(&:package_total_cost).filter_map { |r| r.revenue(price) }.sum
    end

    def package_margin_sum(price, scenario = :max)
      rows.filter_map { |r| r.margin(price, scenario) }.sum
    end

    def role_names
      rows.flat_map { |r| r.roles.keys }.uniq.sort
    end

    private

    def active?(row)
      row.replies.positive? || row.credits.positive? || row.action_credits_total.positive? ||
        row.gap_fix_credits.positive? || row.llm_calls.positive? || row.total_cost.positive? ||
        row.reply_suggestion_cost.positive?
    end

    def days_in_month
      (month_end.to_date - month_start.to_date).to_i
    end

    def parse_month(value)
      Date.strptime(value.to_s, '%Y-%m').beginning_of_month.in_time_zone
    rescue ArgumentError
      Time.current.beginning_of_month
    end

    def names
      Account.order(:name, :id).pluck(:id, :name)
    end

    def binds
      { since: month_start, until: month_end }
    end

    def query(sql)
      ActiveRecord::Base.connection.select_all(ActiveRecord::Base.sanitize_sql([sql, binds])).to_a
    end

    def replies
      @replies ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['n'].to_i] }
        SELECT account_id, count(*) AS n FROM ai_tools_chat_history
        WHERE role = 'assistant' AND created_at >= :since AND created_at < :until GROUP BY 1
      SQL
    end

    def llm
      @llm ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, { calls: r['calls'].to_i, input: r['i'].to_i, output: r['o'].to_i }] }
        SELECT account_id, count(*) AS calls, COALESCE(sum(input_tokens), 0) AS i, COALESCE(sum(output_tokens), 0) AS o
        FROM ai_tools_ai_llm_usages WHERE account_id IS NOT NULL AND created_at >= :since AND created_at < :until
        AND COALESCE(role, '') NOT IN ('embedding', 'gap', 'vision', 'rerank') AND COALESCE(source, '') NOT IN ('playground', 'spoke_describe', 'reply_suggestion', 'gap_faq_test', 'gap_draft_test', 'rag_query_expansion') GROUP BY 1
      SQL
    end

    # Token totals grouped by calculator feature (reply, intent, gap, suggest, spoke, vision).
    def feature_usage
      @feature_usage ||= query(<<~SQL.squish).each_with_object({}) do |r, all|
        SELECT account_id, role, source, count(*) AS n,
               COALESCE(sum(input_tokens), 0) AS i, COALESCE(sum(output_tokens), 0) AS o
        FROM ai_tools_ai_llm_usages
        WHERE account_id IS NOT NULL AND created_at >= :since AND created_at < :until
        GROUP BY 1, 2, 3
      SQL
        feature = feature_category(r['role'].to_s, r['source'].to_s)
        next unless feature

        bucket = ((all[r['account_id'].to_i] ||= {})[feature] ||= { 'input' => 0, 'output' => 0, 'count' => 0 })
        bucket['input'] += r['i'].to_i
        bucket['output'] += r['o'].to_i
        bucket['count'] += r['n'].to_i
      end
    end

    def feature_category(role, source)
      return 'intent' if role == 'intent'
      return 'vision' if role == 'vision'
      return 'spoke' if source == 'spoke_describe'
      return 'suggest' if source == 'reply_suggestion'
      return if %w[embedding playground gap_faq_test gap_draft_test].include?(role) ||
                %w[playground gap_faq_test gap_draft_test].include?(source)
      return 'gap' if role == 'gap'
      return unless %w[chat suggest intent].include?(role) || role.blank?

      'reply'
    end

    def role_costs
      @role_costs ||= query(<<~SQL.squish).each_with_object({}) do |r, h|
        SELECT account_id, CASE WHEN COALESCE(role, '') = 'rerank' OR COALESCE(source, '') = 'rag_query_expansion' THEN 'rerank' ELSE COALESCE(role, 'other') END AS role,
               COALESCE(sum(cost_usd), 0) AS cost
        FROM ai_tools_ai_llm_usages WHERE account_id IS NOT NULL AND created_at >= :since AND created_at < :until
        AND COALESCE(role, '') NOT IN ('embedding', 'gap', 'vision') AND COALESCE(source, '') NOT IN ('playground', 'spoke_describe', 'reply_suggestion', 'gap_faq_test', 'gap_draft_test') GROUP BY 1, 2
      SQL
        (h[r['account_id'].to_i] ||= {})[r['role']] = r['cost'].to_f
      end
    end

    # Playground replies that called the LLM; their calls are kept out of the reply-path queries above.
    def playground
      @playground ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, { runs: r['n'].to_i, cost: r['cost'].to_f, peak: r['peak'].to_f, low: r['low'].to_f }] }
        SELECT account_id, count(*) AS n, COALESCE(sum(cost_usd), 0) AS cost, COALESCE(max(cost_usd), 0) AS peak, COALESCE(min(cost_usd), 0) AS low FROM ai_tools_ai_playground_runs
        WHERE created_at >= :since AND created_at < :until GROUP BY 1
      SQL
    end

    # "Generate with AI" on the spoke form: free for the user, so it is not part of credit cost.
    def spoke
      @spoke ||= query(<<~SQL.squish).group_by { |r| r['account_id'].to_i }.transform_values do |list|
        SELECT account_id, model, count(*) AS n, COALESCE(sum(cost_usd), 0) AS cost, COALESCE(max(cost_usd), 0) AS peak, COALESCE(min(cost_usd), 0) AS low FROM ai_tools_ai_llm_usages
        WHERE source = 'spoke_describe' AND account_id IS NOT NULL AND created_at >= :since AND created_at < :until GROUP BY 1, 2
      SQL
        { runs: list.sum { |r| r['n'].to_i }, cost: list.sum { |r| r['cost'].to_f }, peak: list.map { |r| r['peak'].to_f }.max,
          low: list.map { |r| r['low'].to_f }.min, models: list.map { |r| r['model'].to_s }.compact_blank.sort }
      end
    end

    def rag_cost
      @rag_cost ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['cost'].to_f] }
        SELECT account_id, sum(provider_cost_usd) AS cost FROM ai_tools_rag_reindex_usages
        WHERE created_at >= :since AND created_at < :until GROUP BY 1
      SQL
    end

    def vision_cost
      @vision_cost ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['cost'].to_f] }
        SELECT account_id, sum(cost_usd) AS cost FROM ai_tools_ai_llm_usages
        WHERE role = 'vision' AND account_id IS NOT NULL AND created_at >= :since AND created_at < :until GROUP BY 1
      SQL
    end

    def gap_cost
      @gap_cost ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['cost'].to_f] }
        SELECT account_id, sum(analysis_cost_usd) AS cost FROM ai_tools_ai_unanswered_queries
        WHERE analysed_at >= :since AND analysed_at < :until GROUP BY 1
      SQL
    end

    # LLM cost of FAQ / draft tests run from the Knowledge gaps screen.
    def gap_test_cost
      @gap_test_cost ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['cost'].to_f] }
        SELECT account_id, sum(cost_usd) AS cost FROM ai_tools_ai_llm_usages
        WHERE account_id IS NOT NULL AND source IN ('gap_faq_test', 'gap_draft_test')
          AND created_at >= :since AND created_at < :until GROUP BY 1
      SQL
    end

    # LLM cost of conversation AI reply suggestions (chat + retrieval embedding).
    def reply_suggestion_cost
      @reply_suggestion_cost ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['cost'].to_f] }
        SELECT account_id, sum(cost_usd) AS cost FROM ai_tools_ai_llm_usages
        WHERE account_id IS NOT NULL AND source = 'reply_suggestion'
          AND created_at >= :since AND created_at < :until GROUP BY 1
      SQL
    end

    def gap_fix_credits
      @gap_fix_credits ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['n'].to_i] }
        SELECT account_id, sum(fix_credits_charged) AS n FROM ai_tools_ai_unanswered_queries
        WHERE analysed_at >= :since AND analysed_at < :until GROUP BY 1
      SQL
    end

    def action_credits
      @action_credits ||= begin
        rows = query(<<~SQL.squish)
          SELECT account_id, action, sum(credits) AS n FROM ai_tools_ai_action_charges
          WHERE created_at >= :since AND created_at < :until GROUP BY 1, 2
        SQL
        rows.group_by { |r| r['account_id'].to_i }.transform_values { |list| list.to_h { |r| [r['action'].to_s, r['n'].to_i] } }
      end
    end

    # Credit accounts are charged through the ledger; cycle accounts through the monthly period counter.
    def ledger_credits
      @ledger_credits ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['n'].to_i] }
        SELECT account_id, sum(-delta) AS n FROM ai_tools_ai_credit_transactions
        WHERE reason IN ('usage', 'rag_reindex', 'knowledge_gap_fix', 'ai_action_charge') AND created_at >= :since AND created_at < :until GROUP BY 1
      SQL
    end

    def cycle_credits
      @cycle_credits ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['n'].to_i] }
        SELECT account_id, sum(used) AS n FROM ai_tools_ai_usage_periods
        WHERE period_start >= :since AND period_start < :until GROUP BY 1
      SQL
    end

    def daily(sql)
      query(sql).each_with_object(Hash.new { |h, k| h[k] = Hash.new(0.0) }) { |r, h| h[r['account_id'].to_i][r['day'].to_s] += r['v'].to_f }
    end

    def daily_costs
      @daily_costs ||= begin
        merged = Hash.new { |h, k| h[k] = Hash.new(0.0) }
        [daily(<<~SQL.squish), daily(<<~SQL.squish), daily(<<~SQL.squish), daily(<<~SQL.squish), daily(<<~SQL.squish)].each do |part|
          SELECT account_id, created_at::date AS day, sum(cost_usd) AS v FROM ai_tools_ai_llm_usages
          WHERE account_id IS NOT NULL AND created_at >= :since AND created_at < :until
          AND COALESCE(role, '') NOT IN ('embedding', 'gap', 'vision') AND COALESCE(source, '') NOT IN ('playground', 'spoke_describe', 'reply_suggestion', 'gap_faq_test', 'gap_draft_test') GROUP BY 1, 2
        SQL
          SELECT account_id, created_at::date AS day, sum(provider_cost_usd) AS v FROM ai_tools_rag_reindex_usages
          WHERE created_at >= :since AND created_at < :until GROUP BY 1, 2
        SQL
          SELECT account_id, analysed_at::date AS day, sum(analysis_cost_usd) AS v FROM ai_tools_ai_unanswered_queries
          WHERE analysed_at >= :since AND analysed_at < :until GROUP BY 1, 2
        SQL
          SELECT account_id, created_at::date AS day, sum(cost_usd) AS v FROM ai_tools_ai_llm_usages
          WHERE role = 'vision' AND account_id IS NOT NULL AND created_at >= :since AND created_at < :until GROUP BY 1, 2
        SQL
          SELECT account_id, created_at::date AS day, sum(cost_usd) AS v FROM ai_tools_ai_llm_usages
          WHERE account_id IS NOT NULL AND source IN ('gap_faq_test', 'gap_draft_test')
            AND created_at >= :since AND created_at < :until GROUP BY 1, 2
        SQL
          part.each { |id, days| days.each { |d, v| merged[id][d] += v } }
        end
        merged
      end
    end

    def daily_ledger_credits
      @daily_ledger_credits ||= daily(<<~SQL.squish)
        SELECT account_id, created_at::date AS day, sum(-delta) AS v FROM ai_tools_ai_credit_transactions
        WHERE reason IN ('usage', 'rag_reindex', 'knowledge_gap_fix', 'ai_action_charge') AND created_at >= :since AND created_at < :until GROUP BY 1, 2
      SQL
    end

    def daily_replies
      @daily_replies ||= daily(<<~SQL.squish)
        SELECT account_id, created_at::date AS day, count(*) AS v FROM ai_tools_chat_history
        WHERE role = 'assistant' AND created_at >= :since AND created_at < :until GROUP BY 1, 2
      SQL
    end

    # Cheapest and most expensive cost per credit on a single day. Cycle accounts have no daily credit counter, so replies stand in for credits.
    def rate_range(id)
      (@rate_ranges ||= {})[id] ||= begin
        rates = daily_rates(id)
        rates.empty? ? [nil, nil] : rates.minmax
      end
    end

    def daily_rates(id)
      units = quota_for(id)[:mode] == AiTools::AiQuota::MODE_CREDIT ? daily_ledger_credits[id] : daily_replies[id]
      daily_costs[id].filter_map { |day, cost| cost / units[day] if units[day].positive? && cost.positive? }
    end

    def quota_for(id)
      (@quotas ||= {})[id] ||= AiTools::AiQuota.status(id)
    end

    # [credits in the package, unlimited?]. Credit mode: balance left + credits used this month; cycle mode: reply limit.
    def package_size(id, used_credits)
      quota = quota_for(id)
      return [nil, false] unless quota[:enabled]
      return [quota[:remaining].to_i.clamp(0, nil) + used_credits, false] if quota[:mode] == AiTools::AiQuota::MODE_CREDIT

      quota[:unlimited] ? [nil, true] : [quota[:limit].to_i, false]
    end

    # The configured mode decides the source; a leftover credit account row must not hide cycle usage.
    def credits_for(id)
      quota_for(id)[:mode] == AiTools::AiQuota::MODE_CREDIT ? ledger_credits[id].to_i : cycle_credits[id].to_i
    end
  end
end
