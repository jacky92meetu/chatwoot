module AiQuotaUpdates
  include Events::Types

  def ai_quota_updated(event)
    account = Account.find_by(id: event.data[:account_id])
    return if account.blank?

    broadcast(account, user_tokens(account, account.agents), AI_QUOTA_UPDATED, {
                ai_quota: event.data[:ai_quota],
                rag_reindex_quota: event.data[:rag_reindex_quota]
              })
  end
end
