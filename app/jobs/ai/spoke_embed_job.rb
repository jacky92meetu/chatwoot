module Ai
  class SpokeEmbedJob < ApplicationJob
    queue_as :low

    DEBOUNCE = 10.seconds

    # Many spoke edits in a burst (an import sync) share one run.
    def self.enqueue(account_id)
      return unless Rails.cache.write("ai/spoke_embed/#{account_id}", 1, unless_exist: true, expires_in: DEBOUNCE)

      set(wait: DEBOUNCE + 5.seconds).perform_later(account_id)
    end

    def perform(account_id)
      return if skip_if_ai_disabled(account_id)
      return unless Ai::SpokeRouting.enabled?(account_id)

      Ai::SpokeEmbedder.call(account_id)
    rescue StandardError => e
      Rails.logger.warn("[Ai::SpokeEmbed] account=#{account_id} failed: #{e.message}")
    end
  end
end
