class Api::V1::Accounts::AiToolsAiHandoffController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?

  def show
    render json: Ai::HandoffSettings.payload(Current.account.id)
  end

  def update
    ai_only = ActiveModel::Type::Boolean.new.cast(params[:ai_only_mode]) == true
    render json: Ai::HandoffSettings.update!(Current.account.id, ai_only)
  end
end
