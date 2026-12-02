class Api::V1::Accounts::N8nSpokeConfigsController < Api::V1::Accounts::N8nSettingsController
  before_action :check_spoke_limit, only: :create

  def index
    render json: record_scope.includes(:spoke_import).order(:name).map { |record| serialize_record(record) }
  end

  def render_record(status: :ok)
    render json: serialize_record(@record), status: status
  end

  private

  def settings_model
    N8nSpokeConfig
  end

  def resource_param
    :n8n_spoke_config
  end

  def serialized_attributes
    %i[
      id name description parameters api_template response_template output_template
      ai_data_request_instruction ai_output_instruction is_active created_at updated_at
    ]
  end

  def permitted_params
    raw = params.require(resource_param)
    return super unless raw[:api_url].present?

    {
      name: raw[:name].to_s.strip,
      description: raw[:description].to_s,
      parameters: normalize_json_param(raw[:parameters]) || {},
      response_template: normalize_json_param(raw[:response_template]),
      output_template: raw[:output_template].to_s,
      ai_data_request_instruction: raw[:ai_data_request_instruction].to_s,
      ai_output_instruction: raw[:ai_output_instruction].to_s,
      is_active: ActiveModel::Type::Boolean.new.cast(raw[:is_active]) != false,
      api_template: N8n::SpokeTemplate.build(
        method: raw[:api_method],
        url: raw[:api_url],
        headers: normalize_json_param(raw[:api_headers]) || {},
        body: raw[:api_body]
      )
    }.compact
  end

  def serialize_record(record)
    parsed = N8n::SpokeTemplate.parse(record.api_template)
    record.as_json(only: serialized_attributes).merge(
      api_method: parsed[:method],
      api_url: parsed[:url],
      api_headers: parsed[:headers],
      api_body: parsed[:body],
      source: record.source,
      import_id: record.import_id,
      import_name: record.spoke_import&.name
    )
  end

  def check_spoke_limit
    N8n::Limits.check!(Current.account.id, 'spokes')
  rescue N8n::Limits::LimitError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end
end

