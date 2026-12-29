# Super Admin page to override ENV settings without a restart. See RuntimeSettings.
class SuperAdmin::GlobalSettingsController < SuperAdmin::ApplicationController
  def index
    @overrides = RuntimeSettings.overrides
    @settings = RuntimeSettingsRegistry::SETTINGS.values
    @readonly_keys = RuntimeSettings.readonly_keys
    @managed_keys = ConfigLoader.new.general_configs.pluck('name')
  end

  def update
    change { RuntimeSettings.set(params[:id], params[:value]) }
  end

  def destroy
    change { RuntimeSettings.reset(params[:id]) }
  end

  private

  def change
    yield
    # Names only: values may be secrets.
    Rails.logger.info("RuntimeSettings: #{params[:id]} #{action_name} by super admin #{current_super_admin.id}")
    redirect_to super_admin_global_settings_path, notice: "#{params[:id]} saved. It applies immediately."
  rescue RuntimeSettings::InvalidError => e
    redirect_to super_admin_global_settings_path, alert: e.message
  end
end
