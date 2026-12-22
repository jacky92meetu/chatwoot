# Account admin on/off setting for AI reply suggestions. The super admin switch, daily limit and credit charge are not editable here.
class Api::V1::Accounts::AiToolsAiReplySuggestionController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?

  def show
    render json: Ai::ReplySuggestionFeature.agent_payload(Current.account.id)
  end

  def update
    Ai::ReplySuggestionFeature.update!(Current.account.id, account_enabled: params[:reply_suggestion_account_enabled])
    render json: Ai::ReplySuggestionFeature.agent_payload(Current.account.id)
  end
end
