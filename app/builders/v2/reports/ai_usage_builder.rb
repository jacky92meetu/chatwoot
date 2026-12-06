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
      gap_fix_credits_used: series.sum { |row| row[:gap_fix_credits_used].to_i }
    }
  end

  def series
    @series ||= begin
      buckets = (reply_rows.keys | credit_rows.keys | rag_token_rows.keys | gap_rows.keys).sort
      buckets.map do |bucket|
        {
          date: bucket,
          replies: reply_rows.fetch(bucket, 0),
          credits_used: credit_rows.dig(bucket, :used).to_i,
          credits_granted: credit_rows.dig(bucket, :granted).to_i,
          credits_expired: credit_rows.dig(bucket, :expired).to_i,
          rag_reindex_credits_used: credit_rows.dig(bucket, :rag_used).to_i,
          gap_fix_credits_used: gap_rows.fetch(bucket, 0),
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
          FROM n8n_chat_history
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
               COALESCE(SUM(CASE WHEN reason IN ('usage', 'rag_reindex', 'knowledge_gap_fix') THEN -delta ELSE 0 END), 0) AS used,
               COALESCE(SUM(CASE WHEN reason = 'rag_reindex' THEN -delta ELSE 0 END), 0) AS rag_used,
               COALESCE(SUM(CASE WHEN reason = 'grant' THEN delta ELSE 0 END), 0) AS granted,
               COALESCE(SUM(CASE WHEN reason = 'expiry' THEN -delta ELSE 0 END), 0) AS expired
        FROM n8n_ai_credit_transactions
        WHERE account_id = :account_id
          AND created_at >= :since
          AND created_at < :until
        GROUP BY 1
        ORDER BY 1
      SQL
    ).each_with_object({}) do |row, result|
      result[row['bucket']] = {
        used: row['used'].to_i,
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
          FROM n8n_ai_unanswered_queries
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

  def periods
    rag_by_period = N8nRagReindexUsage.where(account_id: account.id)
                                      .where('created_at >= ? AND created_at < ?', since_time, until_time)
                                      .group(:period_start)
                                      .sum(:input_tokens)

    N8nAiUsagePeriod.where(account_id: account.id)
                    .where('period_end > ? AND period_start < ?', since_time, until_time)
                    .order(period_start: :desc)
                    .limit(24)
                    .map do |period|
      rag_used = rag_by_period[period.period_start].to_i
      {
        period_start: period.period_start.iso8601,
        period_end: period.period_end.iso8601,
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
    N8nAiCreditTransaction.where(account_id: account.id)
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
          FROM n8n_rag_reindex_usages
          WHERE account_id = :account_id
            AND created_at >= :since
            AND created_at < :until
          GROUP BY 1
          ORDER BY 1
        SQL
      )
    ) { |row| [row['bucket'], row['tokens'].to_i] }
  end

  def rag_status
    @rag_status ||= N8n::RagReindexQuota.status(account.id)
  rescue StandardError => e
    Rails.logger.warn("[V2::Reports::AiUsageBuilder] RAG quota status failed: #{e.class}: #{e.message}")
    { enabled: false, mode: current_status[:mode], used: 0, limit: nil, remaining: nil, unlimited: true }
  end

  def current_status
    @current_status ||= N8n::AiQuota.status(account.id)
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
    N8nRagRun.sanitize_sql_array([sql, binds])
  end
end
