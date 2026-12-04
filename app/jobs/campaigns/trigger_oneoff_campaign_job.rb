class Campaigns::TriggerOneoffCampaignJob < ApplicationJob
  queue_as :low

  def perform(campaign)
    return if skip_if_account_suspended(campaign.account, label: 'Campaigns::TriggerOneoffCampaignJob')

    campaign.trigger!
  end
end
