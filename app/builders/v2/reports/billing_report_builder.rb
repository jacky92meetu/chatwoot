# Cycle-scoped billing report for one account. Unlike operational usage reports,
# billing rows are sourced from ai_tools_ai_usage_periods and cycle_id links.
class V2::Reports::BillingReportBuilder
  def initialize(account)
    @account = account
    @account_id = account.id
  end

  def list
    cycles = AiToolsAiUsagePeriod.where(account_id: @account_id).active_first
    { cycles: cycles.map { |cycle| cycle_summary(cycle) } }
  end

  def show(cycle_id)
    cycle = AiToolsAiUsagePeriod.where(account_id: @account_id).find(cycle_id)
    {
      cycle: cycle_summary(cycle).merge(detail: cycle_detail(cycle))
    }
  end

  private

  def cycle_summary(cycle)
    limit = cycle_limit(cycle)
    invoices = AiToolsAiInvoice.where(account_id: @account_id, cycle_id: cycle.id)
    payments = AiToolsAiPayment.where(account_id: @account_id, cycle_id: cycle.id)
    latest_invoice = invoices.latest_first.first
    {
      id: cycle.id,
      period_start: cycle.period_start.iso8601,
      period_end: cycle.period_end.iso8601,
      period_start_date: cycle.period_start.to_date.iso8601,
      period_end_date: cycle.inclusive_period_end_date.iso8601,
      status: cycle.status,
      package_name: package_name(cycle, latest_invoice),
      package_price: latest_invoice&.total.to_f,
      currency: latest_invoice&.currency || SystemCurrency.code,
      credits_used: cycle.used.to_i,
      credits_limit: limit,
      credits_remaining: limit ? [limit - cycle.used.to_i, 0].max : nil,
      rag_tokens: rag_scope(cycle).sum(:input_tokens).to_i,
      invoice_count: invoices.count,
      payment_total: payments.where(status: 'completed').sum(:amount).to_f,
      last_payment_at: payments.where(status: 'completed').maximum(:paid_at)&.iso8601,
      invoice_status: latest_invoice&.status
    }
  end

  def cycle_detail(cycle)
    actions = action_credits(cycle)
    usage_charges = usage_charge_credits(cycle)
    features = feature_breakdown(cycle, actions)
    {
      features: features,
      action_credits: actions,
      usage_charge_credits: usage_charges,
      renewals: renewals(cycle),
      credit_transactions: credit_transactions(cycle),
      invoices: invoices(cycle),
      payments: payments(cycle),
      reconciliation: {
        counter_used: cycle.used.to_i,
        action_credits_total: actions.values.sum.to_i,
        feature_credits_total: features.sum { |row| row[:credits].to_i }
      }
    }
  end

  def feature_breakdown(cycle, actions)
    rag_tokens = rag_scope(cycle).sum(:input_tokens).to_i
    rag_credits = rag_scope(cycle).sum(:credits_charged).to_i
    gap_suggest = actions['gap_suggest'].to_i
    gap_approve = actions['gap_approve'].to_i
    gap_tests = actions['gap_faq_test'].to_i + actions['gap_draft_test'].to_i
    playground = actions['playground'].to_i
    spoke = actions['spoke_describe'].to_i
    reply_suggestion = actions['reply_suggestion'].to_i
    replies_count = chat_replies_count(cycle)
    known = rag_credits + gap_suggest + gap_approve + gap_tests + playground + spoke + reply_suggestion
    reply_credits = [cycle.used.to_i - known, 0].max
    [
      { key: 'replies', count: replies_count, credits: reply_credits },
      { key: 'rag', count: rag_scope(cycle).count, credits: rag_credits, tokens: rag_tokens },
      { key: 'gap_analysis', count: gap_scope(cycle, :analysed_at).count, credits: gap_suggest },
      { key: 'gap_approve', count: gap_approve_count(cycle), credits: gap_approve },
      { key: 'gap_tests', count: action_count(cycle, %w[gap_faq_test gap_draft_test]), credits: gap_tests },
      { key: 'playground', count: playground_scope(cycle).count, credits: playground },
      { key: 'spoke_describe', count: action_count(cycle, ['spoke_describe']), credits: spoke },
      { key: 'reply_suggestion', count: action_count(cycle, ['reply_suggestion']), credits: reply_suggestion }
    ]
  end

  def package_name(cycle, invoice)
    return invoice.package_name if invoice&.package_name.present?

    snapshot = renewal_scope(cycle).order(renewed_at: :desc).first&.package_snapshot.to_h
    return snapshot['package_name'] if snapshot['package_name'].present?

    package = AiTools::PackageCatalog.package_for(@account_id)
    package&.name || package&.slug || 'Customize'
  end

  def cycle_limit(cycle)
    snapshot = renewal_scope(cycle).order(renewed_at: :desc).first&.package_snapshot.to_h
    limit = snapshot['ai_replies_month'].to_i
    if cycle == active_cycle
      current = AiTools::AiQuota.status(@account_id)
      return current[:limit] if current[:mode] == AiTools::AiQuota::MODE_CYCLE
      return nil
    end
    limit.positive? ? limit : nil
  end

  def active_cycle
    @active_cycle ||= AiTools::BillingCycle.current(@account_id, create: false)
  rescue StandardError
    nil
  end

  def cycle_or_legacy(scope, cycle, column = :created_at)
    scope.where(account_id: @account_id)
         .where("#{scope.table_name}.cycle_id = :cycle_id OR " \
                "(#{scope.table_name}.cycle_id IS NULL AND #{scope.table_name}.#{column} >= :start_at AND #{scope.table_name}.#{column} < :end_at)",
                cycle_id: cycle.id, start_at: cycle.period_start, end_at: cycle.period_end)
  end

  def action_scope(cycle)
    cycle_or_legacy(AiToolsAiActionCharge.all, cycle)
  end

  def action_credits(cycle)
    action_scope(cycle).group(:action).sum(:credits).transform_keys(&:to_s)
  end

  def usage_charge_credits(cycle)
    cycle_or_legacy(AiToolsAiUsageCharge.all, cycle).group(:reason).sum(:credits).transform_keys(&:to_s)
  end

  def action_count(cycle, actions)
    action_scope(cycle).where(action: actions).count
  end

  def rag_scope(cycle)
    AiToolsRagReindexUsage.where(account_id: @account_id)
                          .where('cycle_id = :cycle_id OR (cycle_id IS NULL AND (period_start = :period_start OR created_at >= :start_at AND created_at < :end_at))',
                                 cycle_id: cycle.id, period_start: cycle.period_start,
                                 start_at: cycle.period_start, end_at: cycle.period_end)
  end

  def playground_scope(cycle)
    cycle_or_legacy(AiToolsAiPlaygroundRun.all, cycle)
  end

  def gap_scope(cycle, column)
    cycle_or_legacy(AiToolsAiUnansweredQuery.all, cycle, column)
  end

  def gap_approve_count(cycle)
    cycle_or_legacy(AiToolsAiUnansweredQuery.all, cycle, :fix_approved_at).where.not(fix_approved_at: nil).count
  end

  def chat_replies_count(cycle)
    ActiveRecord::Base.connection.select_value(
      ActiveRecord::Base.sanitize_sql_array([
        'SELECT count(*) FROM ai_tools_chat_history WHERE account_id = :a AND role = :role AND ' \
        '(cycle_id = :cycle_id OR (cycle_id IS NULL AND created_at >= :start_at AND created_at < :end_at))',
        { a: @account_id, role: 'assistant', cycle_id: cycle.id, start_at: cycle.period_start, end_at: cycle.period_end }
      ])
    ).to_i
  end

  def renewal_scope(cycle)
    AiToolsAiPackageRenewal.where(account_id: @account_id)
                          .where('cycle_id = :cycle_id OR (cycle_id IS NULL AND period_start = :period_start)',
                                 cycle_id: cycle.id, period_start: cycle.period_start)
  end

  def renewals(cycle)
    renewal_scope(cycle).order(renewed_at: :desc, id: :desc).map do |renewal|
      renewal.as_json(only: %i[id mode reason period_start period_end ai_used_before rag_used_before credits_before
                               top_up_amount credits_after renewed_at actor_id])
              .merge('period_end_date' => renewal.period_end && (renewal.period_end - 1.day).to_date.iso8601)
    end
  end

  def credit_transactions(cycle)
    AiToolsAiCreditTransaction.where(account_id: @account_id, created_at: cycle.period_start...cycle.period_end)
                              .order(created_at: :desc, id: :desc)
                              .map { |tx| tx.as_json(only: %i[id created_at reason delta balance_after note reference_type reference_id]) }
  end

  def invoices(cycle)
    AiToolsAiInvoice.where(account_id: @account_id, cycle_id: cycle.id).latest_first.map do |invoice|
      invoice.as_json(only: %i[id invoice_number status currency package_name subtotal tax_amount total amount_paid
                               issued_on due_on paid_at emailed_at line_items period_start period_end])
    end
  end

  def payments(cycle)
    AiToolsAiPayment.where(account_id: @account_id, cycle_id: cycle.id).latest_first.map do |payment|
      payment.as_json(only: %i[id invoice_id payment_type amount currency method reference status paid_at notes])
    end
  end
end
