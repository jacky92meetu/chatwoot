# Resolves and manages billing cycle rows in ai_tools_ai_usage_periods.
# A cycle row is the immutable owner of its counter and period-scoped usage records.
module AiTools
  class BillingCycle
    CYCLE_REFERENCE_TABLES = %w[
      ai_tools_ai_llm_usages
      ai_tools_ai_usage_charges
      ai_tools_ai_action_charges
      ai_tools_rag_reindex_usages
      ai_tools_rag_embedding_buckets
      ai_tools_chat_history
      ai_tools_ai_playground_runs
      ai_tools_ai_unanswered_queries
      ai_tools_ai_package_renewals
      ai_tools_ai_invoices
      ai_tools_ai_payments
    ].freeze

    def self.current(account_id, period: nil, create: true)
      start_at, end_at = period || AiTools::AiQuota.period_range(account_id)
      unless create
        exists = AiToolsAiUsagePeriod.exists?(account_id: account_id, status: 'active') ||
                 AiToolsAiUsagePeriod.exists?(account_id: account_id, period_start: start_at)
        return nil unless exists
      end

      sync!(account_id, period: [start_at, end_at])
    end

    def self.current_id(account_id, period: nil)
      current(account_id, period: period)&.id
    rescue StandardError => e
      Rails.logger.warn("[AiTools::BillingCycle] current failed account=#{account_id}: #{e.class}: #{e.message}")
      nil
    end

    # Align the stored cycle row with the configured billing period. Existing
    # overlapping cycle rows are folded into the active row so lists never show
    # stale/duplicate periods.
    def self.sync!(account_id, period: nil)
      start_at, end_at = period || AiTools::AiQuota.period_range(account_id)
      AiToolsAiUsagePeriod.transaction do
        target = resolve_target(account_id, start_at, end_at)
        close_other_cycles(account_id, keep_id: target.id)
        overlapping = AiToolsAiUsagePeriod.where(account_id: account_id)
                                          .where.not(id: target.id)
                                          .where('period_start < ? AND period_end > ?', end_at, start_at)
                                          .to_a
        overlapping.each { |row| merge_cycle!(row, target) }
        target
      end
    end

    def self.start_new_cycle!(account_id, period_start:, period_end:)
      AiToolsAiUsagePeriod.transaction do
        row = sync!(account_id, period: [period_start, period_end])
        row.update!(used: 0)
        row
      end
    end

    def self.resolve_target(account_id, start_at, end_at)
      active = AiToolsAiUsagePeriod.where(account_id: account_id, status: 'active')
                                   .order(updated_at: :desc, id: :desc).first
      matching = AiToolsAiUsagePeriod.find_by(account_id: account_id, period_start: start_at)
      target = active || matching
      if target.nil?
        return AiToolsAiUsagePeriod.create!(account_id: account_id, period_start: start_at, period_end: end_at,
                                            status: 'active')
      end

      if target.period_start != start_at
        conflict = AiToolsAiUsagePeriod.where(account_id: account_id, period_start: start_at)
                                       .where.not(id: target.id).first
        merge_cycle!(conflict, target) if conflict
      end
      target.update!(period_start: start_at, period_end: end_at, status: 'active')
      target
    end
    private_class_method :resolve_target

    def self.merge_cycle!(row, target)
      return if row.nil? || row.id == target.id

      connection = AiToolsAiUsagePeriod.connection
      CYCLE_REFERENCE_TABLES.each do |table|
        connection.update(
          "UPDATE #{connection.quote_table_name(table)} " \
          "SET cycle_id = #{connection.quote(target.id)} " \
          "WHERE cycle_id = #{connection.quote(row.id)} AND account_id = #{connection.quote(row.account_id)}"
        )
      end
      row.destroy!
    end
    private_class_method :merge_cycle!

    def self.close_other_cycles(account_id, keep_id: nil)
      scope = AiToolsAiUsagePeriod.where(account_id: account_id, status: 'active')
      scope = scope.where.not(id: keep_id) if keep_id
      scope.update_all(status: 'closed', updated_at: Time.current)
    end
    private_class_method :close_other_cycles
  end
end
