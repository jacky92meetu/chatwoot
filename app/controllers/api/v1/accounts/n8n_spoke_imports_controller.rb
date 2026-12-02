class Api::V1::Accounts::N8nSpokeImportsController < Api::V1::Accounts::N8nSettingsController
  before_action :check_import_limit, only: :create

  def index
    render json: record_scope.order(:name).map { |record| serialize(record) }
  end

  def sync
    record = record_scope.find(params[:id])
    stats = N8n::OpenapiImporter.new(record).sync!
    render json: serialize(record.reload).merge(stats)
  rescue N8n::Limits::LimitError, N8n::OpenapiImporter::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  rescue StandardError => e
    render json: { error: "Import failed: #{e.message}" }, status: :unprocessable_entity
  end

  def render_record(status: :ok)
    render json: serialize(@record), status: status
  end

  private

  def settings_model
    N8nSpokeImport
  end

  def resource_param
    :n8n_spoke_import
  end

  def serialized_attributes
    %i[id name url spec_type last_synced_at last_error is_active created_at updated_at]
  end

  def permitted_params
    permit_resource_params(
      scalar_fields: %i[name url spec_type is_active],
      json_fields: []
    )
  end

  def serialize(record)
    record.as_json(only: serialized_attributes).merge(
      spoke_count: record.spokes.count,
      source: record.spec_type
    )
  end

  def check_import_limit
    N8n::Limits.check!(Current.account.id, 'spoke_imports')
  rescue N8n::Limits::LimitError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end
end
