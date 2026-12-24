# Super Admin JSON endpoints for the labelled AI Hub settings panels.
class SuperAdmin::AiHubSettingsController < SuperAdmin::ApplicationController
  before_action :set_account

  def assistant
    render json: Ai::AssistantSettings.payload(@account.id)
  end

  def update_assistant
    render json: Ai::AssistantSettings.update!(
      @account.id,
      show_name: params[:show_name],
      global_system_prompt: params[:global_system_prompt],
      rag_answer_rules: params.key?(:rag_answer_rules) ? params[:rag_answer_rules] : nil
    )
  end

  def messages
    render json: Ai::MessageSettings.payload(@account.id)
  end

  def update_messages
    render json: Ai::MessageSettings.update!(@account.id, params[:messages])
  end

  def behavior
    render json: Ai::BehaviorSettings.payload(@account.id)
  end

  def update_behavior
    render json: Ai::BehaviorSettings.update!(@account.id, params[:behavior] || {})
  end

  def builtin_intents
    render json: Ai::BuiltinIntentSettings.payload(@account.id)
  end

  def update_builtin_intents
    render json: Ai::BuiltinIntentSettings.update!(@account.id, params[:intents])
  end

  def openrouter
    render json: Ai::OpenRouterSettings.payload(@account.id)
  end

  def update_openrouter
    render json: Ai::OpenRouterSettings.update!(
      @account.id,
      api_key: params[:api_key],
      base_url: params[:base_url],
      clear: params[:clear]
    )
  end

  def spoke_allowed_hosts
    render json: Ai::SpokeAllowedHostsSettings.payload(@account.id)
  end

  def update_spoke_allowed_hosts
    render json: Ai::SpokeAllowedHostsSettings.update!(@account.id, params[:hosts])
  end

  def package_limit
    render json: Ai::PackageLimitSettings.payload(@account.id)
  end

  def update_package_limit
    render json: Ai::PackageLimitSettings.update!(@account.id, params[:values] || {}, current_super_admin)
  end

  def pii
    render json: Ai::PiiSettings.payload(@account.id)
  end

  def update_pii
    enabled = params.key?(:pii_guard_feature_enabled) ? params[:pii_guard_feature_enabled] : params[:pii_guard_enabled]
    render json: Ai::PiiSettings.update_feature!(@account.id, enabled: enabled)
  end

  def rate_limit
    render json: Ai::RateLimitSettings.payload(@account.id)
  end

  def update_rate_limit
    render json: Ai::RateLimitSettings.update!(@account.id, params[:rate_limit] || {})
  end

  def debug
    render json: Ai::DebugSettings.payload(@account.id)
  end

  def update_debug
    render json: Ai::DebugSettings.update!(@account.id, enabled: params[:is_debug])
  end

  rescue_from Ai::AssistantSettings::InvalidError, Ai::MessageSettings::InvalidError,
              Ai::BehaviorSettings::InvalidError, Ai::BuiltinIntentSettings::InvalidError,
              Ai::SpokeAllowedHostsSettings::InvalidError, Ai::PackageLimitSettings::InvalidError,
              Ai::RateLimitSettings::InvalidError do |error|
    render json: { error: error.message }, status: :unprocessable_entity
  end

  private

  def set_account
    @account = Account.find(params[:id])
  end
end