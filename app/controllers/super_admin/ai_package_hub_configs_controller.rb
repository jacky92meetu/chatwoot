# Super Admin-authenticated Hub Config CRUD for the account-scoped AI Hub page.
class SuperAdmin::AiPackageHubConfigsController < SuperAdmin::ApplicationController
  before_action :set_account
  before_action :set_hub_config, only: %i[update destroy]

  def index
    render json: hub_configs.order(:name).as_json(only: serialized_attributes)
  end

  def create
    record = hub_configs.create!(permitted_params)
    render json: record.as_json(only: serialized_attributes), status: :created
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  def update
    @hub_config.update!(permitted_params)
    render json: @hub_config.as_json(only: serialized_attributes)
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  def destroy
    @hub_config.destroy!
    head :no_content
  end

  private

  def set_account
    @account = Account.find(params[:ai_package_id])
  end

  def hub_configs
    # RAG sources are managed on the RAG sources page, not as generic hub configs
    N8nHubConfig.where(account_id: @account.id).where.not(config_type: 'rag_site')
  end

  def set_hub_config
    @hub_config = hub_configs.find(params[:id])
  end

  def serialized_attributes
    %i[id config_type name value default_value description is_active created_at updated_at]
  end

  def permitted_params
    raw = params.require(:n8n_hub_config)
    permitted = raw.permit(%i[config_type name description is_active])
    %i[value default_value].each do |field|
      permitted[field] = normalize_json_param(raw[field]) if raw.key?(field)
    end
    permitted
  end

  def normalize_json_param(value)
    case value
    when ActionController::Parameters
      value.to_unsafe_h
    when Array
      value.map { |item| normalize_json_param(item) }
    else
      value
    end
  end
end
