class Whatsapp::CleanupTenantJob < ApplicationJob
  queue_as :low

  retry_on Whatsapp::EvolutionClient::Error, wait: 30.seconds, attempts: 5

  def perform(account_id)
    return unless Whatsapp::EvolutionClient.configured?

    Whatsapp::TenantSync.cleanup(account_id)
  end
end
