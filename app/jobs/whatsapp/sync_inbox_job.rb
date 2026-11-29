class Whatsapp::SyncInboxJob < ApplicationJob
  queue_as :low

  discard_on ActiveRecord::RecordNotFound
  retry_on Whatsapp::EvolutionClient::Error, wait: 30.seconds, attempts: 5

  def perform(inbox)
    return unless Whatsapp::EvolutionClient.configured?

    Whatsapp::TenantSync.new(inbox.account).sync_inbox(inbox)
  end
end
