class Api::V1::Accounts::AiToolsAiPrivacyController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?

  SETTING = 'piiGuardEnabled'.freeze

  def show
    render json: payload
  end

  def update
    enabled = ActiveModel::Type::Boolean.new.cast(params[:pii_guard_enabled]) == true
    row = AiToolsHubConfig.find_or_initialize_by(account_id: Current.account.id, config_type: 'setting', name: SETTING)
    config = { 'name' => SETTING, 'type' => 'setting', 'value' => enabled }
    row.update!(value: config, default_value: config, is_active: true,
                description: 'Redact personal data from customer messages before they are sent to the LLM.')
    render json: payload
  end

  private

  def payload
    { pii_guard_enabled: Ai::PiiSettings.enabled?(Current.account.id) }
  end
end
