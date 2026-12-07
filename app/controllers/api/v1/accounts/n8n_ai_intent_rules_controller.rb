class Api::V1::Accounts::N8nAiIntentRulesController < Api::V1::Accounts::N8nSettingsController
  private

  def settings_model
    N8nAiIntentRule
  end

  def resource_param
    :n8n_ai_intent_rule
  end

  def serialized_attributes
    %i[id name description keywords reply is_active created_at updated_at]
  end

  def permitted_params
    params.require(resource_param).permit(:name, :description, :reply, :is_active, keywords: [])
  end
end
