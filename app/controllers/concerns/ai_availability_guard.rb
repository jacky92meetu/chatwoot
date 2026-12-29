# Blocks AI execution endpoints while the account's AI master switch is off.
module AiAvailabilityGuard
  extend ActiveSupport::Concern

  private

  def ensure_ai_enabled!
    return if Ai::Availability.enabled?(Current.account.id)

    render json: { error: Ai::Availability::DISABLED_MESSAGE }, status: :forbidden
  end
end
