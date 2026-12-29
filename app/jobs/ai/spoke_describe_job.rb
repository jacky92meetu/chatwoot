# Runs "Generate with AI" for every active API spoke of an import, one at a time, outside the web request.
# Existing instructions of those spokes are replaced. Only one run per account at a time.
class Ai::SpokeDescribeJob < ApplicationJob
  queue_as :low
  sidekiq_options timeout: 1800 if respond_to?(:sidekiq_options)

  RUN_NAME = 'spoke_describe_run'.freeze
  STALE_AFTER = 30.minutes
  FIELDS = Ai::SpokeDescriber::FIELD_SPECS.keys.freeze

  def self.progress(account_id)
    row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: RUN_NAME)
    value = row && (row.value.presence || row.default_value)
    return { 'state' => 'idle' } unless value.is_a?(Hash) && value['value'].is_a?(Hash)

    value['value']
  end

  def self.running?(account_id, import_id = nil)
    data = progress(account_id)
    started = Time.zone.parse(data['started_at'].to_s)
    active = data['state'] == 'running' && started.present? && started > STALE_AFTER.ago
    active && (import_id.nil? || data['import_id'].to_s == import_id.to_s)
  end

  def self.save_progress(account_id, data)
    row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: RUN_NAME)
    row.assign_attributes(value: { 'value' => data }, default_value: { 'value' => data }, is_active: true,
                          description: 'Progress of the last import "Generate with AI" run.')
    row.save!
  end

  # Marks the run as started so the UI locks immediately, then queues the work.
  def self.start(account_id, import)
    total = import.spokes.active.count
    save_progress(account_id, { 'state' => 'running', 'import_id' => import.id, 'started_at' => Time.current.iso8601,
                                'total' => total, 'done' => 0, 'failed' => 0 })
    perform_later(account_id, import.id)
  end

  def perform(account_id, import_id) # rubocop:disable Metrics/AbcSize
    if skip_if_ai_disabled(account_id)
      self.class.save_progress(account_id, { 'state' => 'stopped', 'import_id' => import_id,
                                             'error' => Ai::Availability::DISABLED_MESSAGE })
      return
    end

    spokes = AiToolsSpokeConfig.where(account_id: account_id, import_id: import_id).active.order(:name).to_a
    state = { 'state' => 'running', 'import_id' => import_id, 'started_at' => Time.current.iso8601,
              'total' => spokes.size, 'done' => 0, 'failed' => 0 }
    self.class.save_progress(account_id, state)
    spokes.each { |spoke| process(spoke, account_id, state) }
    self.class.save_progress(account_id, state.merge('state' => 'finished', 'finished_at' => Time.current.iso8601))
  rescue Ai::SpokeDescribeFeature::DisabledError, Ai::SpokeDescribeFeature::InvalidError,
         Ai::ActionCharges::InsufficientCreditsError => e
    self.class.save_progress(account_id, state.merge('state' => 'stopped', 'error' => e.message))
  rescue StandardError => e
    self.class.save_progress(account_id, (state || {}).merge('state' => 'failed', 'error' => e.message.to_s.first(200)))
    raise
  end

  private

  def process(spoke, account_id, state)
    Ai::SpokeDescribeFeature.check!(account_id)
    describe_one(spoke, account_id, state)
    self.class.save_progress(account_id, state)
  end

  def describe_one(spoke, account_id, state)
    parsed = AiTools::SpokeTemplate.parse(spoke.api_template)
    suggestions = Ai::SpokeDescriber.new(
      account_id: account_id, placeholders: AiTools::SpokeRequest.placeholders(spoke.api_template), fields: FIELDS,
      tool: {
        name: spoke.name, method: parsed[:method], url: parsed[:url], description: spoke.description,
        body: parsed[:body], required: spoke.required_parameters, parameters: spoke.parameters || {},
        auth_placeholders: spoke.auth_vars.keys
      }
    ).call
    attrs = suggestions.slice(*FIELDS).select { |_, value| value.is_a?(String) }
    spoke.update!(attrs) if attrs.any?
  rescue Ai::SpokeDescriber::Error, ActiveRecord::RecordInvalid
    state['failed'] += 1
  ensure
    state['done'] += 1
  end
end
