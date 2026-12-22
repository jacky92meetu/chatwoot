class Api::V1::Accounts::AiCreditsController < Api::V1::Accounts::BaseController
  before_action :ensure_super_admin

  def create
    credit_params = params.require(:ai_credit).permit(:amount, :expires_in_days, :note)
    balance = AiTools::AiQuota.add_credits!(
      Current.account.id,
      amount: credit_params[:amount],
      expires_in_days: credit_params[:expires_in_days].presence,
      note: credit_params[:note],
      actor_id: Current.user.id
    )
    render json: { balance: balance, ai_quota: AiTools::AiQuota.status(Current.account.id) }, status: :created
  rescue ArgumentError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def set
    set_params = params.require(:ai_credit_set).permit(:target_balance, :note)
    balance = AiTools::AiQuota.set_credits!(
      Current.account.id,
      target: set_params[:target_balance],
      note: set_params[:note],
      actor_id: Current.user.id
    )
    render json: { balance: balance, ai_quota: AiTools::AiQuota.status(Current.account.id) }, status: :ok
  rescue ArgumentError, ActionController::ParameterMissing => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  def ensure_super_admin
    raise Pundit::NotAuthorizedError unless Current.user.is_a?(SuperAdmin)
  end
end
