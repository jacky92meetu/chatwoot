class Api::V1::Accounts::AiToolsHubGlobalVarsController < Api::V1::Accounts::AiToolsSettingsController
  private

  def settings_model
    AiToolsHubGlobalVar
  end

  def resource_param
    :ai_tools_hub_global_var
  end

  def serialized_attributes
    %i[id name value description is_secret is_active created_at updated_at]
  end

  def permitted_params
    permit_resource_params(
      scalar_fields: %i[name description is_secret is_active],
      json_fields: %i[value]
    )
  end
end
