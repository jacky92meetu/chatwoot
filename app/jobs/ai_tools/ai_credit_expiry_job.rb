module AiTools
  class AiCreditExpiryJob < ApplicationJob
    queue_as :scheduled_jobs

    def perform
      AiTools::AiQuota.expire_due!
    end
  end
end
