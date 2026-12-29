# Re-embeds the approved-FAQ source after a reverted fix removed one of its entries.
class Ai::GapRevertIndexJob < ApplicationJob
  queue_as :low

  def perform(account_id)
    account = Account.find_by(id: account_id)
    source = AiToolsRagSource.find_by(account_id: account_id, name: Ai::GapFaqWriter::SOURCE_NAME)
    return unless account && source && !skip_if_account_suspended(account_id)
    return if skip_if_ai_disabled(account_id)

    Ai::RagIndexer.index_file(account, source, force: true)
  end
end
