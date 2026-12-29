class WebhookJob < ApplicationJob
  queue_as :medium
  #  There are 3 types of webhooks, account, inbox and agent_bot
  def perform(url, payload, webhook_type = :account_webhook, secret: nil, delivery_id: nil)
    if payload.is_a?(Hash)
      account_id = payload.dig(:account, :id) || payload.dig('account', 'id')
      return if account_id && skip_if_account_suspended(account_id, label: 'WebhookJob')
    end

    Webhooks::Trigger.execute(url, payload, webhook_type, secret: secret, delivery_id: delivery_id)
    Ai::DeliveryTimingJob.track(payload) if webhook_type == :api_inbox_webhook
  end
end
