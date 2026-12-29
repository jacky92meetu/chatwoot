# Re-embeds one "Knowledge Gap Answers" entry after it is created or edited.
class Ai::GapFaqEntryIndexJob < ApplicationJob
  queue_as :low
  sidekiq_options timeout: 120

  def perform(entry_id)
    entry = AiToolsAiGapFaqEntry.find_by(id: entry_id)
    return unless entry && !skip_if_account_suspended(entry.account_id)
    return if skip_if_ai_disabled(entry.account_id)

    source = AiToolsRagSource.find_by(account_id: entry.account_id, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME)
    return unless source

    AiTools::RagReindexQuota.ensure_available!(
      entry.account_id, message: 'Not enough AI credits to index this answer. Please top up AI credits and try again.'
    )
    Ai::RagIndexer.index_entry(entry.account, source, Ai::GapFaqWriter.entry_key(source, entry), entry.indexed_text)
  rescue StandardError => e
    Rails.logger.warn("[Ai::GapFaqEntryIndexJob] entry=#{entry_id} #{e.class}: #{e.message}")
  end
end
