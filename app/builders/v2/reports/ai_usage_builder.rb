class V2::Reports::AiUsageBuilder
  include DateRangeHelper
  include TimezoneHelper

  MAX_RANGE_DAYS = 366
  GROUP_BY_OPTIONS = %w[day week month year].freeze

  attr_reader :account, :params

  def initialize(account, params)
    @account = account
    @params = params
  end

  def build
    {
      mode: current_status[:mode],
      enabled: current_status[:enabled],
      summary: summary,
      series: series,
      periods: periods,
      transactions: transactions,
      rag_reindex: rag_status
    }
  end

  private

  def summary
    {
      ai_replies: series.sum { |row| row[:replies] },
      credits_used: series.sum { |row| row[:credits_used] },
      credits_granted: series.sum { |row| row[:credits_granted] },
      credits_expired: series.sum { |row| row[:credits_expired] },
      credit_balance: current_status[:remaining].to_i,
      cycle_used: current_status[:used].to_i,
      cycle_limit: current_status[:limit],
      period_start: current_status[:period_start],
      period_end: current_status[:period_end],
      reset_at: current_status[:reset_at],
      expires_at: current_status[:expires_at],
      rag_reindex_used: rag_status[:credits_used].to_i,
      rag_reindex_limit: nil,
      rag_reindex_remaining: nil,
      rag_reindex_unlimited: rag_status[:unlimited],
      rag_reindex_period_start: rag_status[:period_start],
      rag_reindex_period_end: rag_status[:period_end],
      rag_reindex_credits_used: series.sum { |row| row[:rag_reindex_credits_used].to_i },
      rag_reindex_tokens_used: series.sum { |row| row[:rag_reindex_tokens].to_i },
      rag_reindex_paused: rag_status[:paused],
      rag_reindex_pending_pages: rag_status[:pending_pages].to_i,
      rag_reindex_pending_chunks: rag_status[:pending_chunks].to_i,
      rag_tokens_per_credit: rag_status[:tokens_per_credit],
      gap_fix_credits_used: series.sum { |row| row[:gap_fix_credits_used].to_i },
      gap_approve_credits_used: series.sum { |row| row[:gap_approve_credits_used].to_i },
      reply_credits_used: reply_credits_used,
      range_credits_used: range_credits_used,
      action_credits_used: series.sum { |row| row[:action_credits_used].to_i },
      spoke_describe_credits_used: series.sum { |row| row[:spoke_describe_credits_used].to_i },
      reply_suggestion_credits_used: series.sum { |row| row[:reply_suggestion_credits_used].to_i },
      gap_suggest_credits_used: series.sum { |row| row[:gap_suggest_credits_used].to_i },
      gap_test_credits_used: series.sum { |row| row[:gap_test_credits_used].to_i },
      playground_credits_used: series.sum { |row| row[:playground_credits_used].to_i },
      gap_analysis_count: gap_analysis_count,
      gap_approve_count: gap_approve_count,
      gap_suggest_count: gap_analysis_count,
      gap_test_count: action_counts['gap_faq_test'].to_i + action_counts['gap_draft_test'].to_i,
      playground_runs: playground_runs,
      spoke_runs: spoke_runs,
      reply_suggestion_runs: reply_suggestion_runs
    }
  end

  def reply_credits_used
    if current_status[:mode] == AiTools::AiQuota::MODE_CREDIT
      series.sum { |row| row[:reply_credits_used].to_i }
    elsif current_cycle_covered?
      [current_status[:used].to_i - rag_reindex_credits_used - gap_fix_credits_used - action_credits_used, 0].max
    else
      # Historical / partial cycle ranges have no daily cycle counter; stored assistant replies stand in.
      series.sum { |row| row[:replies].to_i }
    end
  end

  def range_credits_used
    if current_status[:mode] == AiTools::AiQuota::MODE_CREDIT
      series.sum { |row| row[:credits_used].to_i }
    else
      reply_credits_used + rag_reindex_credits_used + gap_fix_credits_used + action_credits_used
    end
  end

  def rag_reindex_credits_used
    series.sum { |row| row[:rag_reindex_credits_used].to_i }
  end

  def gap_fix_credits_used
    series.sum { |row| row[:gap_fix_credits_used].to_i }
  end

  def action_credits_used
    series.sum { |row| row[:action_credits_used].to_i }
  end

  def current_cycle_covered?
    period_start = current_status[:period_start]
    period_end = current_status[:period_end]
    return false if period_start.blank? || period_end.blank?

    start_date = Time.zone.parse(period_start).to_date
    end_date = Time.zone.parse(period_end).to_date - 1.day
    since_time.to_date <= start_date && until_time.to_date >= end_date
  rescue ArgumentError
    false
  end

  def action_counts
    @action_counts ||= AiToolsAiActionCharge.where(account_id: account.id, created_at: since_time...until_time)
                                       .group(:action).count.transform_keys(&:to_s)
  end

  def gap_analysis_count
    connection.select_value(sanitize(<<~SQL.squish, account_id: account.id, since: since_time, until: until_time)).to_i
      SELECT count(*) FROM ai_tools_ai_unanswered_queries
      WHERE account_id = :account_id AND analysed_at >= :since AND analysed_at < :until
    SQL
  end

  def gap_approve_count
    connection.select_value(sanitize(<<~SQL.squish, account_id: account.id, since: since_time, until: until_time)).to_i
      SELECT count(*) FROM ai_tools_ai_unanswered_queries
      WHERE account_id = :account_id AND fix_approved_at >= :since AND fix_approved_at < :until
    SQL
  end

  def playground_runs
    AiToolsAiPlaygroundRun.where(account_id: account.id, created_at: since_time...until_time).count
  end

  def reply_suggestion_runs
    AiToolsAiLlmUsage.where(account_id: account.id, source: 'reply_suggestion', kind: 'chat', created_at: since_time...until_time).count
  end

  def spoke_runs
    AiToolsAiLlmUsage.where(account_id: account.id, source: 'spoke_describe', created_at: since_time...until_time).count
  end

  def series
    @series ||= begin
      buckets = (reply_rows.keys | credit_rows.keys | rag_token_rows.keys | gap_rows.keys | action_rows.keys).sort
      buckets.map do |bucket|
        actions = action_rows.fetch(bucket, {})
        {
          date: bucket,
          replies: reply_rows.fetch(bucket, 0),
          credits_used: credit_rows.dig(bucket, :used).to_i,
          credits_granted: credit_rows.dig(bucket, :granted).to_i,
          credits_expired: credit_rows.dig(bucket, :expired).to_i,
          reply_credits_used: current_status[:mode] == AiTools::AiQuota::MODE_CREDIT ? credit_rows.dig(bucket, :reply_used).to_i : reply_rows.fetch(bucket, 0),
          rag_reindex_credits_used: current_status[:mode] == AiTools::AiQuota::MODE_CREDIT ? credit_rows.dig(bucket, :rag_used).to_i : rag_credit_rows.fetch(bucket, 0),
          gap_fix_credits_used: gap_rows.fetch(bucket, 0),
          gap_approve_credits_used: actions['gap_approve'].to_i,
          action_credits_used: actions.except('gap_approve').values.sum(&:to_i),
          spoke_describe_credits_used: actions['spoke_describe'].to_i,
          reply_suggestion_credits_used: actions['reply_suggestion'].to_i,
          gap_suggest_credits_used: actions['gap_suggest'].to_i,
          gap_test_credits_used: actions['gap_faq_test'].to_i + actions['gap_draft_test'].to_i,
          playground_credits_used: actions['playground'].to_i,
          rag_reindex_tokens: rag_token_rows.fetch(bucket, 0)
        }
      end
    end
  end

  def reply_rows
    return @reply_rows if defined?(@reply_rows)

    @reply_rows = rows_to_hash(
      connection.select_all(
        sanitize(<<~SQL.squish, account_id: account.id, since: since_time, until: until_time, offset_minutes: timezone_offset_minutes)
          SELECT to_char(date_trunc('#{group_by}', created_at + make_interval(mins => :offset_minutes)), 'YYYY-MM-DD') AS bucket,
                 count(*) AS count
          FROM ai_tools_chat_history
          WHERE account_id = :account_id
            AND role = 'assistant'
            AND created_at >= :since
            AND created_at < :until
          GROUP BY 1
          ORDER BY 1
        SQL
      )
    ) { |row| [row['bucket'], row['count'].to_i] }
  end

  def credit_rows
    return @credit_rows if defined?(@credit_rows)

    @credit_rows = connection.select_all(
      sanitize(<<~SQL.squish, account_id: account.id, since: since_time, until: until_time, offset_minutes: timezone_offset_minutes)
        SELECT to_char(date_trunc('#{group_by}', created_at + make_interval(mins => :offset_minutes)), 'YYYY-MM-DD') AS bucket,
               COALESCE(SUM(CASE WHEN reason IN ('usage', 'rag_reindex', 'knowledge_gap_fix', 'ai_action_charge') THEN -delta ELSE 0 END), 0) AS used,
               COALESCE(SUM(CASE WHEN reason = 'usage' THEN -delta ELSE 0 END), 0) AS reply_used,
               COALESCE(SUM(CASE WHEN reason = 'rag_reindex' THEN -delta ELSE 0 END), 0) AS rag_used,
               COALESCE(SUM(CASE WHEN reason = 'grant' THEN delta ELSE 0 END), 0) AS granted,
               COALESCE(SUM(CASE WHEN reason = 'expiry' THEN -delta ELSE 0 END), 0) AS expired
        FROM ai_tools_ai_credit_transactions
        WHERE account_id = :account_id
          AND created_at >= :since
          AND created_at < :until
        GROUP BY 1
        ORDER BY 1
      SQL
    ).each_with_object({}) do |row, result|
      result[row['bucket']] = {
        used: row['used'].to_i,
        reply_used: row['reply_used'].to_i,
        rag_used: row['rag_used'].to_i,
        granted: row['granted'].to_i,
        expired: row['expired'].to_i
      }
    end
  end

  # Gap-fix charges are recorded on the gap itself, which also covers cycle mode where there is no credit ledger.
  def gap_rows
    return @gap_rows if defined?(@gap_rows)

    @gap_rows = rows_to_hash(
      connection.select_all(
        sanitize(<<~SQL.squish, account_id: account.id, since: since_time, until: until_time, offset_minutes: timezone_offset_minutes)
          SELECT to_char(date_trunc('#{group_by}', analysed_at + make_interval(mins => :offset_minutes)), 'YYYY-MM-DD') AS bucket,
                 COALESCE(SUM(fix_credits_charged), 0) AS credits
          FROM ai_tools_ai_unanswered_queries
          WHERE account_id = :account_id
            AND fix_credits_charged > 0
            AND analysed_at >= :since
            AND analysed_at < :until
          GROUP BY 1
          ORDER BY 1
        SQL
      )
    ) { |row| [row['bucket'], row['credits'].to_i] }
  end

  # Per-click charges are logged separately from the ledger so cycle-mode accounts also get the breakdown.
  def action_rows
    return @action_rows if defined?(@action_rows)

    @action_rows = connection.select_all(
      sanitize(<<~SQL.squish, account_id: account.id, since: since_time, until: until_time, offset_minutes: timezone_offset_minutes)
        SELECT to_char(date_trunc('#{group_by}', created_at + make_interval(mins => :offset_minutes)), 'YYYY-MM-DD') AS bucket,
               action, COALESCE(SUM(credits), 0) AS credits
        FROM ai_tools_ai_action_charges
        WHERE account_id = :account_id
          AND created_at >= :since
          AND created_at < :until
        GROUP BY 1, 2
        ORDER BY 1
      SQL
    ).each_with_object({}) do |row, result|
      (result[row['bucket']] ||= {})[row['action'].to_s] = row['credits'].to_i
    end
  end

  def periods
    rag_by_period = AiToolsRagReindexUsage.where(account_id: account.id)
                                      .where('created_at >= ? AND created_at < ?', since_time, until_time)
                                      .group(:period_start)
                                      .sum(:input_tokens)

    AiToolsAiUsagePeriod.where(account_id: account.id)
                    .where('period_end > ? AND period_start < ?', since_time, until_time)
                    .active_first
                    .limit(24)
                    .map do |period|
      rag_used = rag_by_period[period.period_start].to_i
      {
        period_start: period.period_start.iso8601,
        period_end: period.period_end.iso8601,
        period_end_date: period.inclusive_period_end_date.iso8601,
        used: period.used,
        limit: current_status[:limit],
        remaining: current_status[:limit] ? [current_status[:limit] - period.used, 0].max : nil,
        rag_reindex_used: rag_used,
        rag_reindex_limit: nil,
        rag_reindex_remaining: nil
      }
    end
  end

  def transactions
    AiToolsAiCreditTransaction.where(account_id: account.id)
                          .where(created_at: since_time...until_time)
                          .order(created_at: :desc)
                          .limit(100)
                          .map do |transaction|
      {
        id: transaction.id,
        created_at: transaction.created_at.iso8601,
        reason: transaction.reason,
        delta: transaction.delta,
        balance_after: transaction.balance_after,
        note: transaction.note,
        reference_type: transaction.reference_type,
        reference_id: transaction.reference_id
      }
    end
  end

  def rag_token_rows
    return @rag_token_rows if defined?(@rag_token_rows)

    @rag_token_rows = rows_to_hash(
      connection.select_all(
        sanitize(<<~SQL.squish, account_id: account.id, since: since_time, until: until_time, offset_minutes: timezone_offset_minutes)
          SELECT to_char(date_trunc('#{group_by}', created_at + make_interval(mins => :offset_minutes)), 'YYYY-MM-DD') AS bucket,
                 COALESCE(SUM(input_tokens), 0) AS tokens
          FROM ai_tools_rag_reindex_usages
          WHERE account_id = :account_id
            AND created_at >= :since
            AND created_at < :until
          GROUP BY 1
          ORDER BY 1
        SQL
      )
    ) { |row| [row['bucket'], row['tokens'].to_i] }
  end

  def rag_credit_rows
    return @rag_credit_rows if defined?(@rag_credit_rows)

    @rag_credit_rows = rows_to_hash(
      connection.select_all(
        sanitize(<<~SQL.squish, account_id: account.id, since: since_time, until: until_time, offset_minutes: timezone_offset_minutes)
          SELECT to_char(date_trunc('#{group_by}', created_at + make_interval(mins => :offset_minutes)), 'YYYY-MM-DD') AS bucket,
                 COALESCE(SUM(credits_charged), 0) AS credits
          FROM ai_tools_rag_reindex_usages
          WHERE account_id = :account_id
            AND created_at >= :since
            AND created_at < :until
          GROUP BY 1
          ORDER BY 1
        SQL
      )
    ) { |row| [row['bucket'], row['credits'].to_i] }
  end

  def rag_status
    @rag_status ||= AiTools::RagReindexQuota.status(account.id)
  rescue StandardError => e
    Rails.logger.warn("[V2::Reports::AiUsageBuilder] RAG quota status failed: #{e.class}: #{e.message}")
    { enabled: false, mode: current_status[:mode], used: 0, limit: nil, remaining: nil, unlimited: true }
  end

  def current_status
    @current_status ||= AiTools::AiQuota.status(account.id)
  rescue StandardError => e
    Rails.logger.warn("[V2::Reports::AiUsageBuilder] quota status failed: #{e.class}: #{e.message}")
    { enabled: false, mode: 'cycle', remaining: 0, used: 0, limit: nil }
  end

  def rows_to_hash(rows)
    rows.each_with_object({}) { |row, result| result.store(*yield(row)) }
  end

  def since_time
    @since_time ||= (range&.begin || MAX_RANGE_DAYS.days.ago).to_time
  end

  def until_time
    @until_time ||= (range&.end || Time.current).to_time
  end

  def group_by
    @group_by ||= GROUP_BY_OPTIONS.include?(params[:group_by].to_s) ? params[:group_by].to_s : 'day'
  end

  def timezone
    @timezone ||= timezone_name_from_offset(params[:timezone_offset]) || 'UTC'
  end

  def timezone_offset_minutes
    @timezone_offset_minutes ||= (params[:timezone_offset].to_f * 60).round
  end

  def connection
    ActiveRecord::Base.connection
  end

  def sanitize(sql, binds)
    AiToolsRagRun.sanitize_sql_array([sql, binds])
  end
end
