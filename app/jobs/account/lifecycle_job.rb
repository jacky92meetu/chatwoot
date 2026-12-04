class Account::LifecycleJob < ApplicationJob
  queue_as :low

  def perform(account_id, previous_status, current_status)
    account = Account.find_by(id: account_id)
    return unless account

    Account::LifecycleService.new(account, previous_status: previous_status, current_status: current_status).perform
  end
end
