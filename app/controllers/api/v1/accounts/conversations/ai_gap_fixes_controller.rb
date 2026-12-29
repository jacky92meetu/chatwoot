# Knowledge gap fixes of this conversation that have a suggested answer waiting for approval.
class Api::V1::Accounts::Conversations::AiGapFixesController < Api::V1::Accounts::Conversations::BaseController
  include AiAvailabilityGuard
  before_action :check_admin_authorization?, only: :approve
  before_action :ensure_ai_enabled!, only: :approve

  def index
    render json: { enabled: Ai::GapFeature.fix_enabled?(Current.account.id),
                   ai_enabled: Ai::Availability.enabled?(Current.account.id),
                   can_approve: Current.account_user&.administrator? == true,
                   gaps: pending.map { |gap| serialize(gap) } }
  end

  def approve
    gap = pending.find(params[:id])
    Ai::GapFaqWriter.new(gap, user: Current.user, question: params[:question], answer: params[:answer]).call
    render json: serialize(gap.reload)
  rescue Ai::GapFaqWriter::Error, Ai::ActionCharges::InsufficientCreditsError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  def pending
    AiToolsAiUnansweredQuery.where(account_id: Current.account.id, conversation_id: @conversation.id, status: 'open', fix_status: 'ready')
                        .order(:id)
  end

  def serialize(gap)
    analysis = gap.ai_analysis.to_h
    { id: gap.id, question: gap.question, fix_status: gap.fix_status, faq_question: analysis['faq_question'],
      faq_answer: analysis['faq_answer'], answer_found: analysis['answer_found'] == true, agent_evidence: analysis['agent_evidence'] == true,
      confidence: analysis['confidence'] }
  end
end
