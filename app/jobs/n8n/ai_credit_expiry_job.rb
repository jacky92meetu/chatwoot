module N8n
  class AiCreditExpiryJob < ApplicationJob
    queue_as :scheduled_jobs

    def perform
      N8n::AiQuota.expire_due!
    end
  end
end
