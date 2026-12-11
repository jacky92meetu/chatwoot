class Api::V1::Accounts::N8nSpokeImportsController < Api::V1::Accounts::N8nSettingsController
  before_action :check_import_limit, only: :create
  before_action :reject_while_describing, only: %i[create update destroy sync bulk] # rubocop:disable Rails/LexicallyScopedActionFilter

  def index
    render json: record_scope.order(:name).map { |record| serialize(record) }
  end

  def create
    @record = record_scope.new(permitted_params)
    N8n::SpokeImportAuth.new(@record).save!(token: auth_token)
    render json: serialize(@record.reload), status: :created
  rescue N8n::SpokeImportAuth::Error, ActiveRecord::RecordInvalid => e
    render json: { error: error_message(e) }, status: :unprocessable_entity
  end

  def update
    @record.assign_attributes(permitted_params)
    reset_sync_state = import_configuration_changed?
    @record.last_synced_at = nil if reset_sync_state
    @record.last_error = nil if reset_sync_state

    N8nSpokeImport.transaction do
      N8n::SpokeImportAuth.new(@record).save!(token: auth_token)
    end

    render json: serialize(@record.reload)
  rescue N8n::SpokeImportAuth::Error, ActiveRecord::RecordInvalid => e
    render json: { error: error_message(e) }, status: :unprocessable_entity
  end

  def sync
    record = record_scope.find(params[:id])
    stats = N8n::OpenapiImporter.new(record).sync!
    record.reload
    describing = record.auto_describe && record.is_active && record.spokes.active.exists?
    Ai::SpokeDescribeJob.start(Current.account.id, record) if describing
    render json: serialize(record).merge(stats).merge(describing: describing)
  rescue N8n::Limits::LimitError, N8n::OpenapiImporter::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  rescue StandardError => e
    render json: { error: "Import failed: #{e.message}" }, status: :unprocessable_entity
  end

  def describe_progress
    render json: Ai::SpokeDescribeJob.progress(Current.account.id).merge(
      locked: Ai::SpokeDescribeJob.running?(Current.account.id)
    )
  end

  def preview
    record = N8nSpokeImport.new(account_id: Current.account.id, url: params[:url].to_s.strip)
    render json: N8n::OpenapiImporter.new(record).preview
  rescue N8n::OpenapiImporter::Error => e
    render json: { error: e.message }, status: :unprocessable_entity
  rescue StandardError => e
    render json: { error: "Fetch failed: #{e.message}" }, status: :unprocessable_entity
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
    %i[
      id name url spec_type last_synced_at last_error is_active auto_describe
      auth_type auth_name auth_prefix auth_body_template auth_global_var_name
      created_at updated_at
    ]
  end

  def permitted_params
    permitted = permit_resource_params(
      scalar_fields: %i[
        name url spec_type is_active auto_describe
        auth_type auth_name auth_prefix auth_body_template auth_global_var_name auth_token
      ],
      json_fields: []
    )
    permitted.delete(:auth_token)
    permitted
  end

  def serialize(record)
    record.as_json(only: serialized_attributes).merge(
      spoke_count: record.spokes.count,
      source: record.spec_type,
      status: record.status,
      token_configured: record.token_configured?
    )
  end

  def auth_token
    params.dig(resource_param, :auth_token).to_s
  end

  def import_configuration_changed?
    %i[url spec_type auth_type auth_name auth_prefix auth_body_template auth_global_var_name].any? do |attribute|
      @record.will_save_change_to_attribute?(attribute)
    end
  end

  def error_message(error)
    error.is_a?(ActiveRecord::RecordInvalid) ? error.record.errors.full_messages.to_sentence : error.message
  end

  def reject_while_describing
    return unless Ai::SpokeDescribeJob.running?(Current.account.id)

    render json: { error: 'AI generation is still running. Please wait until it finishes.' }, status: :locked
  end

  def check_import_limit
    N8n::Limits.check!(Current.account.id, 'spoke_imports')
  rescue N8n::Limits::LimitError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end
end
