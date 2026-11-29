class Whatsapp::SyncTenantJob < ApplicationJob
  queue_as :low

  retry_on Whatsapp::EvolutionClient::Error, wait: 30.seconds, attempts: 5

  def perform(account)
    return unless Whatsapp::EvolutionClient.configured?

    Whatsapp::TenantSync.new(account).update
  end
end
