class Api::V1::Accounts::AiToolsSpokeConfigsController < Api::V1::Accounts::AiToolsSettingsController
  include AiAvailabilityGuard
  before_action :ensure_ai_enabled!, only: %i[test verify verify_pending describe]
  before_action :check_spoke_limit, only: :create
  before_action :reject_while_describing, only: %i[update destroy bulk] # rubocop:disable Rails/LexicallyScopedActionFilter
  before_action :check_test_rate, only: %i[test verify describe]

  TEST_LIMIT_PER_HOUR = 30

  def index
    render json: record_scope.includes(:spoke_import).order(:name).map { |record| serialize_record(record) }
  end

  def create
    @record = record_scope.create!(permitted_params)
    stamp_verification(@record)
    render_record(status: :created)
  end

  def update
    @record.update!(permitted_params)
    stamp_verification(@record)
    render_record
  end

  # Runs the API once with temporary inputs. Works for a saved spoke (id) or an unsaved form (api_template/api_url).
  def test
    template, parameters, auth_vars = test_template
    result = AiTools::SpokeTester.new(account_id: Current.account.id, api_template: template, parameters: parameters,
                                  inputs: test_inputs, auth_vars: auth_vars).call
    result[:input_fields] = AiTools::SpokeTester.input_fields(template, parameters, Current.account.id, auth_vars: auth_vars)
    if result[:ok]
      digest = AiToolsSpokeConfig.new(api_template: template, parameters: parameters).verification_digest
      result[:verification_token] = AiTools::SpokeTester.issue_token(Current.account.id, digest)
    end
    render json: result
  end

  # Whether the "Generate with AI" button is available, and how many generations are left today.
  def describe_status
    render json: Ai::SpokeDescribeFeature.payload(Current.account.id)
                                         .merge(usage: Ai::UsageSummary.for(Current.account.id))
  end

  # Drafts the description/instructions from the response of a successful verify (sent by the form).
  # Nothing is saved; the admin reviews the draft in the form.
  def describe
    account_id = Current.account.id
    preview = params[:preview].to_s.strip.first(AiTools::SpokeTester::PREVIEW_CHARS)
    Ai::SpokeDescribeFeature.check!(account_id)
    render json: { ok: true, suggestions: describe_fields(account_id, preview) }
  rescue Ai::SpokeDescribeFeature::DisabledError => e
    render json: { ok: false, error: e.message }, status: :forbidden
  rescue Ai::SpokeDescribeFeature::InvalidError => e
    render json: { ok: false, error: e.message }, status: :too_many_requests
  rescue Ai::SpokeDescriber::Error => e
    render json: { ok: false, error: e.message }, status: :unprocessable_entity
  end

  # Tests a saved spoke and marks it verified when the call succeeds.
  def verify
    spoke = record_scope.find(params[:id])
    result = AiTools::SpokeTester.new(account_id: Current.account.id, api_template: spoke.api_template,
                                  parameters: spoke.parameters, inputs: test_inputs,
                                  auth_vars: spoke.auth_vars).call
    spoke.mark_verified! if result[:ok]
    render json: result.merge(spoke: serialize_record(spoke.reload))
  end

  def verify_pending
    account_id = Current.account.id
    return render json: Ai::SpokeVerifyJob.progress(account_id).merge(pending: pending_count) if request.get?

    unless Ai::SpokeVerifyJob.running?(account_id)
      Ai::SpokeVerifyJob.save_progress(account_id, { 'state' => 'running', 'started_at' => Time.current.iso8601,
                                                     'total' => [pending_count, Ai::SpokeVerifyJob::MAX_PER_RUN].min, 'done' => 0,
                                                     'passed' => 0, 'failed' => 0, 'skipped' => 0, 'results' => [] })
      Ai::SpokeVerifyJob.perform_later(account_id)
    end
    render json: Ai::SpokeVerifyJob.progress(account_id).merge(pending: pending_count), status: :accepted
  end

  def render_record(status: :ok)
    render json: serialize_record(@record), status: status
  end

  private

  def settings_model
    AiToolsSpokeConfig
  end

  def resource_param
    :ai_tools_spoke_config
  end

  def serialized_attributes
    %i[
      id name description parameters required_parameters api_template response_template output_template
      ai_intent_instruction ai_data_request_instruction ai_output_instruction is_active is_destructive created_at updated_at
    ]
  end

  def permitted_params
    raw = params.require(resource_param)
    return { is_active: ActiveModel::Type::Boolean.new.cast(raw[:is_active]) != false } if raw[:api_url].blank?

    {
      name: raw[:name].to_s.strip,
      description: raw[:description].to_s,
      parameters: normalize_json_param(raw[:parameters]) || {},
      required_parameters: Array(raw[:required_parameters]).map(&:to_s).compact_blank.uniq,
      response_template: normalize_json_param(raw[:response_template]),
      output_template: raw[:output_template].to_s,
      ai_intent_instruction: raw[:ai_intent_instruction].to_s,
      ai_data_request_instruction: raw[:ai_data_request_instruction].to_s,
      ai_output_instruction: raw[:ai_output_instruction].to_s,
      is_active: ActiveModel::Type::Boolean.new.cast(raw[:is_active]) != false,
      is_destructive: destructive_param(raw),
      api_template: AiTools::SpokeTemplate.build(
        method: raw[:api_method],
        url: raw[:api_url],
        headers: normalize_json_param(raw[:api_headers]) || {},
        body: raw[:api_body]
      )
    }.compact
  end

  def destructive_param(raw)
    ActiveModel::Type::Boolean.new.cast(raw[:is_destructive]) == true || raw[:api_method].to_s.upcase == "DELETE"
  end

  def serialize_record(record)
    parsed = AiTools::SpokeTemplate.parse(record.api_template)
    record.as_json(only: serialized_attributes).merge(
      api_method: parsed[:method],
      api_url: parsed[:url],
      api_headers: parsed[:headers],
      api_body: parsed[:body],
      status: record.status,
      verified_at: record.verified_at,
      source: record.source,
      import_id: record.import_id,
      import_name: record.spoke_import&.name,
      auth_placeholder: record.spoke_import&.auth_placeholder
    )
  end

  def describe_fields(account_id, preview)
    template, parameters, auth_vars = test_template
    raw = params[resource_param] || {}
    Ai::SpokeDescriber.new(
      account_id: account_id,
      placeholders: AiTools::SpokeRequest.placeholders(template), preview: preview,
      tool: {
        name: raw[:name], method: raw[:api_method], url: raw[:api_url],
        description: raw[:description], body: raw[:api_body],
        required: raw[:required_parameters], parameters: parameters || {}, auth_placeholders: auth_vars.keys
      }
    ).call
  end

  def pending_count
    record_scope.active.count { |spoke| !spoke.verified? }
  end

  def test_inputs
    value = params[:inputs]
    value.respond_to?(:to_unsafe_h) ? value.to_unsafe_h : {}
  end

  def test_template
    spoke = params[:id].present? ? record_scope.find(params[:id]) : nil
    raw = params[resource_param]
    return [spoke.api_template, spoke.parameters, spoke.auth_vars] if raw.blank? && spoke

    attrs = submitted_template_attrs(params.require(resource_param))
    [attrs[:api_template].to_s, attrs[:parameters] || {}, spoke&.auth_vars || {}]
  end

  def submitted_template_attrs(raw)
    return { api_template: raw[:api_template], parameters: normalize_json_param(raw[:parameters]) } if raw[:api_url].blank?

    permitted_params
  end

  # A token from a successful test of exactly this template marks the saved spoke as verified.
  def stamp_verification(record)
    token = params.dig(resource_param, :verification_token)
    record.mark_verified! if token.present? && AiTools::SpokeTester.token_valid?(token, Current.account.id, record.verification_digest)
  end

  def check_test_rate
    key = "spoke_test:#{Current.account.id}:#{Time.current.strftime('%Y%m%d%H')}"
    count = Rails.cache.increment(key, 1, expires_in: 1.hour).to_i
    return if count <= TEST_LIMIT_PER_HOUR

    render json: { ok: false, error: 'Too many tests this hour. Please try again later.' }, status: :too_many_requests
  end

  def reject_while_describing
    spoke = record_scope.find_by(id: params[:id])
    return unless spoke&.import_id && Ai::SpokeDescribeJob.running?(Current.account.id, spoke.import_id)

    render json: { error: 'AI generation is still running for this import. Please wait until it finishes.' }, status: :locked
  end

  def check_spoke_limit
    AiTools::Limits.check!(Current.account.id, 'spokes')
  rescue AiTools::Limits::LimitError => e
    render json: { error: e.message }, status: :unprocessable_entity
  end
end
