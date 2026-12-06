# Superadmin report: per-account AI usage, provider cost and credits for one calendar month.
# Reply-path LLM cost comes from n8n_ai_llm_usages (recorded since that table shipped); RAG
# embedding and gap analysis cost come from the tables that already stored them, so older months stay complete.
module Ai
  class UsageCostReport
    SEPARATE_ROLES = %w[embedding gap].freeze
    Row = Struct.new(:account_id, :account_name, :replies, :credits, :llm_calls, :input_tokens, :output_tokens,
                     :reply_cost, :rag_cost, :gap_cost, :roles, keyword_init: true) do
      def total_cost
        reply_cost.to_f + rag_cost.to_f + gap_cost.to_f
      end

      def revenue(price)
        credits * price.to_f
      end

      def margin(price)
        revenue(price) - total_cost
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
        Row.new(account_id: id, account_name: name, replies: replies[id].to_i, credits: credits_for(id),
                llm_calls: llm[id]&.dig(:calls).to_i, input_tokens: llm[id]&.dig(:input).to_i,
                output_tokens: llm[id]&.dig(:output).to_i, reply_cost: roles.values.sum,
                rag_cost: rag_cost[id].to_f, gap_cost: gap_cost[id].to_f, roles: roles)
      end.select { |r| active?(r) }.sort_by { |r| -r.total_cost }
    end

    def totals
      @totals ||= Row.new(account_id: nil, account_name: 'Total', replies: rows.sum(&:replies), credits: rows.sum(&:credits),
                          llm_calls: rows.sum(&:llm_calls), input_tokens: rows.sum(&:input_tokens),
                          output_tokens: rows.sum(&:output_tokens), reply_cost: rows.sum(&:reply_cost),
                          rag_cost: rows.sum(&:rag_cost), gap_cost: rows.sum(&:gap_cost),
                          roles: rows.flat_map { |r| r.roles.to_a }.each_with_object(Hash.new(0)) { |(k, v), h| h[k] += v })
    end

    def role_names
      rows.flat_map { |r| r.roles.keys }.uniq.sort
    end

    private

    def active?(row)
      row.replies.positive? || row.credits.positive? || row.llm_calls.positive? || row.total_cost.positive?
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
        SELECT account_id, count(*) AS n FROM n8n_chat_history
        WHERE role = 'assistant' AND created_at >= :since AND created_at < :until GROUP BY 1
      SQL
    end

    def llm
      @llm ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, { calls: r['calls'].to_i, input: r['i'].to_i, output: r['o'].to_i }] }
        SELECT account_id, count(*) AS calls, COALESCE(sum(input_tokens), 0) AS i, COALESCE(sum(output_tokens), 0) AS o
        FROM n8n_ai_llm_usages WHERE account_id IS NOT NULL AND created_at >= :since AND created_at < :until
        AND COALESCE(role, '') NOT IN ('embedding', 'gap') GROUP BY 1
      SQL
    end

    def role_costs
      @role_costs ||= query(<<~SQL.squish).each_with_object({}) { |r, h| (h[r['account_id'].to_i] ||= {})[r['role']] = r['cost'].to_f }
        SELECT account_id, COALESCE(role, 'other') AS role, COALESCE(sum(cost_usd), 0) AS cost
        FROM n8n_ai_llm_usages WHERE account_id IS NOT NULL AND created_at >= :since AND created_at < :until
        AND COALESCE(role, '') NOT IN ('embedding', 'gap') GROUP BY 1, 2
      SQL
    end

    def rag_cost
      @rag_cost ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['cost'].to_f] }
        SELECT account_id, sum(provider_cost_usd) AS cost FROM n8n_rag_reindex_usages
        WHERE created_at >= :since AND created_at < :until GROUP BY 1
      SQL
    end

    def gap_cost
      @gap_cost ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['cost'].to_f] }
        SELECT account_id, sum(analysis_cost_usd) AS cost FROM n8n_ai_unanswered_queries
        WHERE analysed_at >= :since AND analysed_at < :until GROUP BY 1
      SQL
    end

    # Credit accounts are charged through the ledger; cycle accounts through the monthly period counter.
    def ledger_credits
      @ledger_credits ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['n'].to_i] }
        SELECT account_id, sum(-delta) AS n FROM n8n_ai_credit_transactions
        WHERE reason IN ('usage', 'rag_reindex', 'knowledge_gap_fix') AND created_at >= :since AND created_at < :until GROUP BY 1
      SQL
    end

    def cycle_credits
      @cycle_credits ||= query(<<~SQL.squish).to_h { |r| [r['account_id'].to_i, r['n'].to_i] }
        SELECT account_id, sum(used) AS n FROM n8n_ai_usage_periods
        WHERE period_start >= :since AND period_start < :until GROUP BY 1
      SQL
    end

    def credit_mode_ids
      @credit_mode_ids ||= query('SELECT account_id FROM n8n_ai_credit_accounts').map { |r| r['account_id'].to_i }.to_set
    end

    def credits_for(id)
      credit_mode_ids.include?(id) ? ledger_credits[id].to_i : cycle_credits[id].to_i
    end
  end
end
