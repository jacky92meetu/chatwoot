# Tests every pending (enabled but unverified) API spoke of an account, one at a time, outside the web request.
class Ai::SpokeVerifyJob < ApplicationJob
  queue_as :low
  sidekiq_options timeout: 600 if respond_to?(:sidekiq_options)

  MAX_PER_RUN = 25
  # Request-body placeholder that can be verified with a harmless sample payload.
  SAMPLE_INPUTS = { 'data' => '{"verify":true}' }.freeze
  RUN_NAME = 'spoke_verify_run'.freeze

  def self.run_row(account_id)
    AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: RUN_NAME)
  end

  def self.progress(account_id)
    row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: RUN_NAME)
    value = row && (row.value.presence || row.default_value)
    return { 'state' => 'idle' } unless value.is_a?(Hash) && value['value'].is_a?(Hash)

    prune_deleted(account_id, value['value'])
  end

  # Results of spokes deleted since the run, or skipped/failed ones that are verified now (e.g. imported APIs,
  # which are always verified), must not linger in the panel.
  def self.prune_deleted(account_id, data)
    results = data['results']
    return data unless results.is_a?(Array) && results.any?

    spokes = AiToolsSpokeConfig.where(account_id: account_id, name: results.pluck('name')).index_by(&:name)
    kept = results.select do |r|
      spoke = spokes[r['name']]
      spoke && !(r['outcome'] != 'passed' && spoke.verified?)
    end
    return data if kept.size == results.size

    counts = kept.map { |r| r['outcome'] }.tally
    data.merge('results' => kept, 'total' => kept.size, 'done' => kept.size, 'passed' => counts['passed'].to_i,
               'failed' => counts['failed'].to_i, 'skipped' => counts['skipped'].to_i)
  end

  def self.running?(account_id)
    progress = self.progress(account_id)
    started = Time.zone.parse(progress['started_at'].to_s)
    progress['state'] == 'running' && started.present? && started > 15.minutes.ago
  end

  def self.save_progress(account_id, data)
    row = run_row(account_id)
    row.assign_attributes(value: { 'value' => data }, default_value: { 'value' => data }, is_active: true,
                          description: 'Progress of the last "verify all pending" run.')
    row.save!
  end

  def perform(account_id)
    return if skip_if_ai_disabled(account_id)

    pending = AiToolsSpokeConfig.where(account_id: account_id).active.order(:name).reject(&:verified?)
    batch = pending.first(MAX_PER_RUN)
    state = { 'state' => 'running', 'started_at' => Time.current.iso8601, 'total' => batch.size,
              'done' => 0, 'passed' => 0, 'failed' => 0, 'skipped' => 0, 'remaining' => pending.size - batch.size, 'results' => [] }
    self.class.save_progress(account_id, state)
    batch.each { |spoke| verify_one(spoke, account_id, state) }
    self.class.save_progress(account_id, state.merge('state' => 'finished', 'finished_at' => Time.current.iso8601))
  rescue StandardError => e
    self.class.save_progress(account_id, (state || {}).merge('state' => 'failed', 'error' => e.message.to_s.first(200)))
    raise
  end

  private

  def verify_one(spoke, account_id, state)
    needed = AiTools::SpokeTester.input_fields(spoke.api_template, spoke.parameters, account_id, auth_vars: spoke.auth_vars)
    inputs = body_inputs(spoke, needed)
    inputs = inputs.merge(SAMPLE_INPUTS.slice(*(needed - inputs.keys)))
    needed -= inputs.keys
    if needed.any?
      state['skipped'] += 1
      record(state, spoke, 'skipped', "Needs test input: #{needed.join(', ')}")
    else
      res = AiTools::SpokeTester.new(account_id: account_id, api_template: spoke.api_template, parameters: spoke.parameters,
                                 inputs: inputs, auth_vars: spoke.auth_vars).call
      spoke.mark_verified! if res[:ok]
      state[res[:ok] ? 'passed' : 'failed'] += 1
      record(state, spoke, res[:ok] ? 'passed' : 'failed', res[:ok] ? nil : res[:error])
    end
    state['done'] += 1
    self.class.save_progress(account_id, state)
  end

  # Values for the needed fields found (by key name, at any depth) in a JSON request body.
  def body_inputs(spoke, needed)
    body = AiTools::SpokeRequest.build(spoke.api_template, {})[:body].to_s
    parsed = JSON.parse(body)
    found = needed.index_with { |name| find_value(parsed, name) }
    found.select { |_, v| [String, Numeric, TrueClass, FalseClass].any? { |k| v.is_a?(k) } }
         .reject { |_, v| v.to_s.strip.empty? || v.to_s.match?(AiTools::SpokeRequest::PLACEHOLDER) }
  rescue JSON::ParserError, ArgumentError
    {}
  end

  def find_value(node, name)
    case node
    when Hash then node.key?(name) ? node[name] : node.each_value.lazy.filter_map { |v| find_value(v, name) }.first
    when Array then node.lazy.filter_map { |v| find_value(v, name) }.first
    end
  end

  def record(state, spoke, outcome, message)
    state['results'] << { 'name' => spoke.name, 'outcome' => outcome, 'message' => message }.compact
  end
end
