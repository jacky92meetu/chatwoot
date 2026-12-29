# Status (switches, daily meter) and generation of the AI reply suggestion shown in the conversation reply box.
class Api::V1::Accounts::Conversations::AiReplySuggestionsController < Api::V1::Accounts::Conversations::BaseController
  include AiAvailabilityGuard
  before_action :ensure_ai_enabled!, only: :create
  rescue_from Ai::ActionCharges::InsufficientCreditsError do |error|
    render json: { error: error.message }, status: :unprocessable_entity
  end

  def show
    render json: Ai::ReplySuggestionFeature.agent_payload(Current.account.id)
  end

  def create
    render json: Ai::ReplySuggester.new(conversation: @conversation, user: Current.user,
                                        instruction: params[:instruction].to_s.strip.presence).call
  rescue Ai::ReplySuggestionFeature::DisabledError => e
    render json: { error: e.message }, status: :forbidden
  rescue Ai::ReplySuggestionFeature::InvalidError => e
    render json: { error: e.message }, status: :too_many_requests
  rescue Ai::OpenRouter::RateLimitError => e
    render json: { error: e.message, retry_after: e.retry_after }, status: :too_many_requests
  rescue Ai::ReplySuggester::Error, Ai::OpenRouter::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  end
end
