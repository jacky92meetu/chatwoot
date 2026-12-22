class Api::V1::Accounts::AiToolsAiAssistantController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?

  def show
    render json: Ai::AssistantSettings.payload(Current.account.id)
  end

  def update
    render json: Ai::AssistantSettings.update!(
      Current.account.id,
      show_name: params[:show_name],
      global_system_prompt: params[:global_system_prompt],
      rag_answer_rules: params.key?(:rag_answer_rules) ? params[:rag_answer_rules] : nil
    )
  rescue Ai::AssistantSettings::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end
end
