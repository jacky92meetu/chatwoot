class Notification::PushNotificationJob < ApplicationJob
  queue_as :default

  def perform(notification)
    return if skip_if_account_suspended(notification.account, label: 'Notification::PushNotificationJob')

    Notification::PushNotificationService.new(notification: notification).perform
  end
end
