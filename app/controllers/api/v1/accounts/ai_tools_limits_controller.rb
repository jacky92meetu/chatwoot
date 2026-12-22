class Api::V1::Accounts::AiToolsLimitsController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?

  def show
    render json: { limits: AiTools::Limits.status(Current.account.id), ai_usage: Ai::UsageSummary.for(Current.account.id) }
  end

  def ai_usage
    render json: Ai::UsageSummary.for(Current.account.id)
  end
end
