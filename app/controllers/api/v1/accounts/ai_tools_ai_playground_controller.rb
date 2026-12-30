class Api::V1::Accounts::AiToolsAiPlaygroundController < Api::V1::Accounts::BaseController
  include AiAvailabilityGuard
  before_action :check_admin_authorization?
  before_action :ensure_ai_enabled!
  rescue_from Ai::ActionCharges::InsufficientCreditsError do |error|
    render json: { error: error.message }, status: :unprocessable_entity
  end

  def create
    message = params[:message].to_s.strip
    if message.blank?
      render json: { error: 'Message is required' }, status: :unprocessable_entity
      return
    end

    result = Ai::HubPlayground.new(
      account: Current.account,
      message: message,
      history: params[:history],
      pending_spoke: params[:pending_spoke],
      pending_handoff: params[:pending_handoff],
      customer_phone: params[:customer_phone],
      session_id: params[:session_id]
    ).call
    trace = result[:trace]
    if trace.is_a?(Hash)
      trace[:rag_source_labels] = Ai::RagSourceLabels.new(Current.account.id).labels_for(trace[:rag_sources])
    end
    render json: result
  rescue Ai::OpenRouter::RateLimitError => e
    render json: { error: e.message, retry_after: e.retry_after }, status: :too_many_requests
  rescue StandardError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end
end
