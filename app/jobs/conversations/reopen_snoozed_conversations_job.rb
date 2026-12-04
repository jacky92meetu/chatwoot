class Conversations::ReopenSnoozedConversationsJob < ApplicationJob
  queue_as :low

  def perform
    Conversation.joins(:account)
                .where(status: :snoozed, snoozed_until: 3.days.ago..Time.current)
                .where(accounts: { status: Account.statuses[:active] })
                .find_each(batch_size: 100, &:open!)
  end
end
