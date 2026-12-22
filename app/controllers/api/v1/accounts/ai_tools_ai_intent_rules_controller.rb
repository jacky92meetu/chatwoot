class Api::V1::Accounts::AiToolsAiIntentRulesController < Api::V1::Accounts::AiToolsSettingsController
  def create
    AiTools::Limits.check!(Current.account.id, 'keyword_rules')
    super
  rescue AiTools::Limits::LimitError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  private

  def settings_model
    AiToolsAiIntentRule
  end

  def resource_param
    :ai_tools_ai_intent_rule
  end

  def serialized_attributes
    %i[id name description keywords reply is_active created_at updated_at]
  end

  def permitted_params
    params.require(resource_param).permit(:name, :description, :reply, :is_active, keywords: [])
  end
end
