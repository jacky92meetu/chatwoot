class Api::V1::Accounts::AiQuotaController < Api::V1::Accounts::BaseController
  def show
    quota = N8n::AiQuota.status(Current.account.id)
    render json: quota.merge(rag_reindex_quota: N8n::RagReindexQuota.status(Current.account.id))
  end
end
