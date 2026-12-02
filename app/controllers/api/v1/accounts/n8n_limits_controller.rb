class Api::V1::Accounts::N8nLimitsController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?

  def show
    render json: { limits: N8n::Limits.status(Current.account.id) }
  end
end
