# Indexes one uploaded RAG text file immediately. Website and URL sources are
# handled by Ai::RagIndexJob; uploaded files are refreshed by re-uploading them.
class Ai::RagFileIndexJob < ApplicationJob
  queue_as :ai_rag
  sidekiq_options timeout: 600

  def perform(account_id, hub_config_id)
    return if skip_if_account_suspended(account_id)

    account = Account.find_by(id: account_id)
    config = N8nHubConfig.find_by(id: hub_config_id, account_id: account_id, config_type: 'rag_site')
    return unless account && config

    Ai::RagIndexer.index_file(account, config, force: true)
  end
end
