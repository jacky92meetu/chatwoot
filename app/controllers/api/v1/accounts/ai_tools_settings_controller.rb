class Api::V1::Accounts::AiToolsSettingsController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?
  before_action :fetch_record, only: %i[show update destroy]
  rescue_from Ai::ActionCharges::InsufficientCreditsError do |error|
    render json: { error: error.message }, status: :unprocessable_entity
  end

  def index
    render json: record_scope.order(:name).as_json(only: serialized_attributes)
  end

  def show
    render_record
  end

  def create
    @record = record_scope.create!(permitted_params)
    render_record(status: :created)
  end

  def update
    @record.update!(permitted_params)
    render_record
  end

  def destroy
    @record.destroy!
    head :no_content
  end

  def bulk
    action = params[:bulk_action].to_s
    records = bulk_scope.to_a
    return render_bulk_error('No records selected') if records.empty?

    ids = records.map(&:id)
    if %w[activate deactivate].include?(action)
      column = bulk_toggle_column
      return render_bulk_error('This resource cannot be toggled') unless column

      records.each { |record| record.update!(column => action == 'activate') }
      return render json: { updated: ids.size, ids: ids, active: action == 'activate' }
    end

    return render_bulk_error('Unsupported bulk action') unless action == 'delete'

    records.each(&:destroy!)
    render json: { deleted: ids.size, ids: ids }
  end
  private

  def bulk_scope
    ids = Array(params[:ids]).flat_map { |id| id.to_s.split(',') }.compact_blank
    return record_scope.where(id: ids) if ids.any? && !select_all?
    return record_scope if select_all?

    record_scope.none
  end

  def select_all?
    ActiveModel::Type::Boolean.new.cast(params[:select_all]) == true
  end

  def bulk_toggle_column
    'is_active' if settings_model.column_names.include?('is_active')
  end

  def render_bulk_error(message)
    render json: { error: message }, status: :unprocessable_entity
  end

  def record_scope
    settings_model.where(account_id: Current.account.id)
  end

  def fetch_record
    @record = record_scope.find(params[:id])
  end

  def render_record(status: :ok)
    render json: @record.as_json(only: serialized_attributes), status: status
  end

  def permit_resource_params(scalar_fields:, json_fields: [])
    raw_params = params.require(resource_param)
    permitted = raw_params.permit(*scalar_fields)

    json_fields.each do |field|
      permitted[field] = normalize_json_param(raw_params[field]) if raw_params.key?(field)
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
