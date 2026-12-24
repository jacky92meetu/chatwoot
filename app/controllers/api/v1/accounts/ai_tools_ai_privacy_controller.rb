class Api::V1::Accounts::AiToolsAiPrivacyController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?

  def show
    render json: Ai::PiiSettings.payload(Current.account.id)
  end

  def update
    render json: Ai::PiiSettings.update!(Current.account.id, enabled: params[:pii_guard_enabled])
  end
end
