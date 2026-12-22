class AiTools::ProvisionAccountJob < ApplicationJob
  queue_as :default

  def perform(account, inbox = nil)
    AiTools::AccountProvisioner.new(account).perform(inbox: inbox)
  end
end
