class Whatsapp::ConnectionAlertsJob < ApplicationJob
  queue_as :low

  def perform(inbox_id)
    inbox = Inbox.find_by(id: inbox_id)
    return unless inbox

    Whatsapp::ConnectionAlerts.sync(inbox, inbox.whatsapp_health)
  end
end
