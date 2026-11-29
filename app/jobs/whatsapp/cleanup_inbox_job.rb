class Whatsapp::CleanupInboxJob < ApplicationJob
  queue_as :low

  retry_on Whatsapp::EvolutionClient::Error, wait: 30.seconds, attempts: 5

  def perform(inbox_id)
    return unless Whatsapp::EvolutionClient.configured?

    Whatsapp::TenantSync.cleanup_inbox(inbox_id)
  end
end
