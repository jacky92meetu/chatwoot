class Api::V1::Accounts::AiQuotaController < Api::V1::Accounts::BaseController
  def show
    quota = N8n::AiQuota.status(Current.account.id)
    render json: quota.merge(rag_reindex_quota: N8n::RagReindexQuota.status(Current.account.id),
                             package_name: N8n::PackageCatalog.package_for(Current.account.id)&.name,
                             gap_fix_credits_used: gap_fix_credits_used(quota))
  end

  private

  # Gap-fix charges only reach the credit ledger in credit mode, so the gaps table is the source for both modes.
  def gap_fix_credits_used(quota)
    since = quota[:period_start].present? ? Time.zone.parse(quota[:period_start]) : Time.current.beginning_of_month
    N8nAiUnansweredQuery.where(account_id: Current.account.id, analysed_at: since..).sum(:fix_credits_charged).to_i
  end
end
