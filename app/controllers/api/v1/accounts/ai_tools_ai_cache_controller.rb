class Api::V1::Accounts::AiToolsAiCacheController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?

  def show
    render json: settings.payload
  end

  def update
    render json: settings.update!(enabled: params[:cache_enabled], expiry_hours: params[:cache_expiry_hours])
  rescue Ai::CacheSettings::InvalidError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end

  def destroy
    render json: settings.clear!
  end

  private

  def settings
    Ai::CacheSettings.new(Current.account.id)
  end
end
