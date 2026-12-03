class Api::V1::Accounts::AiQuotaController < Api::V1::Accounts::BaseController
  def show
    render json: N8n::AiQuota.status(Current.account.id)
  end
end
