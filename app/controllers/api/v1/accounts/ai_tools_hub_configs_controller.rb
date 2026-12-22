class Api::V1::Accounts::AiToolsHubConfigsController < Api::V1::Accounts::AiToolsSettingsController
  private

  def check_admin_authorization?
    raise Pundit::NotAuthorizedError unless Current.user.is_a?(SuperAdmin)

    super
  end

  def settings_model
    AiToolsHubConfig
  end

  def record_scope
    super.where.not(id: AiToolsHubConfig.where(config_type: 'setting', name: Ai::ModelProviders::NAME).select(:id))
  end

  def resource_param
    :ai_tools_hub_config
  end

  def serialized_attributes
    %i[id config_type name value default_value description is_active created_at updated_at]
  end

  def permitted_params
    permit_resource_params(
      scalar_fields: %i[config_type name description is_active],
      json_fields: %i[value default_value]
    )
  end
end
