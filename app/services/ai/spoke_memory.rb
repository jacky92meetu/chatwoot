# Short-lived, contact/inbox-scoped memory for API spokes.
# It is a cache only: Redis misses fall back to chat history and live API calls.
module Ai
  class SpokeMemory
    PREFIX = 'ai-spoke-memory'.freeze
    VERSION = 1
    TTL = 24.hours.to_i
    MAX_ENTITIES = 5
    MAX_EVENTS = 5
    MAX_BYTES = 12 * 1024
    MAX_STRING = 300
    SENSITIVE_KEY = /(token|secret|password|authorization|api[_-]?key|access[_-]?token|refresh[_-]?token)/i

    attr_reader :key

    def initialize(account_id:, conversation_id:, inbox_id: nil, contact_inbox_id: nil, contact_id: nil,
                   session_id: nil, enabled: true)
      @account_id = account_id
      @conversation_id = conversation_id
      @inbox_id = inbox_id
      @contact_inbox_id = contact_inbox_id
      @contact_id = contact_id
      @session_id = session_id
      @scope_id = session_id.present? ? "playground:#{session_id}" : conversation_id.to_s
      @key = build_key
      @enabled = enabled && @scope_id.present?
    end

    def enabled?
      @enabled
    end

    # Compact prompt context: recent IDs and the last touched record.
    def context_hint
      state = read
      return '' unless state

      last = state['last']
      parts = []
      if last.is_a?(Hash) && last['s'].present?
        parts << "Last API operation: #{last['s']}"
        parts << "record: #{last['id']}" if last['id'].present?
        parts << "provided: #{JSON.generate(last['p'])}" if last['p'].present?
        parts << "response: #{JSON.generate(last['r'])}" if last['r'].present?
      end
      ids = state['ents'].is_a?(Hash) ? state['ents'].keys.last(3) : []
      parts << "recent IDs: #{ids.join(', ')}" if ids.any?
      parts.join('. ')
    end

    def pending_action
      state = read
      action = state&.dig('pa')
      action if action.is_a?(Hash)
    end

    def store_pending_action(action)
      state = read || fresh_state
      state = fresh_state unless state['cid'].to_s == @scope_id.to_s
      state['pa'] = compact(action)
      write(state)
    end

    def clear_pending_action
      state = read
      return true unless state&.key?('pa')

      state.delete('pa')
      write(state)
    end

    # Fill only missing path/record IDs. Never fill optional update values.
    def required_ids(needed)
      state = read
      id = state&.dig('last', 'id').to_s
      return {} if id.blank?

      keys = Array(needed).select { |key| key.to_s == 'id' || key.to_s.end_with?('_id') }
      last_key = state.dig('last', 'k').to_s
      key = keys.find do |candidate|
        candidate.to_s == last_key ||
          (last_key == 'id' && candidate.to_s.end_with?('_id')) ||
          (candidate.to_s == 'id' && last_key.end_with?('_id'))
      end
      key ? { key => id } : {}
    end

    def remember(spoke:, params:, request:, response:, method:)
      return false unless enabled?

      state = read || fresh_state
      state = fresh_state unless state['cid'].to_s == @scope_id.to_s
      now = Time.current.iso8601
      method = method.to_s.upcase
      record_id = record_id(params, response)
      record_key = record_key(params)
      provided = compact(params)

      if method == 'DELETE'
        state['ents'].delete(record_id) if record_id.present?
        state['last'] = nil if record_id.present? && state.dig('last', 'id').to_s == record_id
      else
        body = request_body(request)
        state['last'] = {
          's' => spoke.to_s,
          'k' => record_key,
          'id' => record_id,
          'p' => provided,
          'b' => body,
          'r' => compact(response),
          'ts' => now
        }.compact
        if record_id.present?
          state['ents'][record_id] = {
            't' => entity_type(record_key, spoke),
            'r' => compact(response),
            'ts' => now
          }
        end
      end

      event = { 's' => spoke.to_s, 'id' => record_id, 'f' => provided.keys, 'm' => method, 'ts' => now }
      state['ev'] = (Array(state['ev']) + [event]).last(MAX_EVENTS)
      state['ents'] = trim_entities(state['ents'])
      state['ts'] = now
      write(state)
    rescue StandardError => e
      Rails.logger.warn("[Ai::SpokeMemory] could not remember #{spoke}: #{e.class}: #{e.message}")
      false
    end

    private

    def build_key
      if @session_id.present?
        "#{PREFIX}:playground:#{@account_id}:#{safe_key(@session_id)}"
      elsif @contact_inbox_id.present?
        "#{PREFIX}:#{@account_id}:#{@inbox_id || 'no-inbox'}:ci:#{@contact_inbox_id}"
      elsif @contact_id.present?
        "#{PREFIX}:#{@account_id}:#{@inbox_id || 'no-inbox'}:contact:#{@contact_id}"
      else
        "#{PREFIX}:#{@account_id}:conversation:#{@conversation_id}"
      end
    end

    def safe_key(value)
      value.to_s.gsub(/[^A-Za-z0-9_-]/, '')
    end

    def fresh_state
      { 'v' => VERSION, 'cid' => @scope_id.to_s, 'ts' => Time.current.iso8601, 'ents' => {}, 'ev' => [] }
    end

    def read
      return nil unless enabled?

      raw = Redis::Alfred.get(@key)
      return nil if raw.blank?

      parsed = JSON.parse(raw)
      if parsed['cid'].to_s != @scope_id.to_s
        Redis::Alfred.delete(@key)
        return nil
      end

      parsed
    rescue StandardError => e
      Rails.logger.warn("[Ai::SpokeMemory] could not read #{@key}: #{e.class}: #{e.message}")
      nil
    end

    def write(state)
      state = fit(state)
      Redis::Alfred.set(@key, JSON.generate(state), ex: TTL)
      true
    rescue StandardError => e
      Rails.logger.warn("[Ai::SpokeMemory] could not write #{@key}: #{e.class}: #{e.message}")
      false
    end

    def fit(state)
      state['ents'] = trim_entities(state['ents'])
      state['ev'] = Array(state['ev']).last(MAX_EVENTS)
      while JSON.generate(state).bytesize > MAX_BYTES
        if state['ents'].any?
          state['ents'].delete(state['ents'].keys.first)
        elsif state['ev'].any?
          state['ev'].shift
        elsif state['last'].is_a?(Hash)
          state['last'] = state['last'].slice('s', 'k', 'id', 'ts')
        else
          break
        end
      end
      state
    end

    def trim_entities(entities)
      return {} unless entities.is_a?(Hash)

      entities.sort_by { |_, value| value['ts'].to_s }.last(MAX_ENTITIES).to_h
    end

    def record_id(params, response)
      from_params = params.find { |key, value| key.to_s.end_with?('_id') && value.present? }
      return from_params.last.to_s if from_params

      find_id(response).to_s.presence
    end

    def request_body(request)
      body = request.is_a?(Hash) ? request[:body] : nil
      return nil if body.blank?

      body = JSON.parse(body) if body.is_a?(String)
      compact(body)
    rescue StandardError
      nil
    end

    def find_id(value)
      case value
      when Hash
        direct = %w[id item_id customer_id order_id contact_id].find { |key| value[key].present? }
        return value[direct] if direct

        value.each_value do |child|
          found = find_id(child)
          return found if found.present?
        end
      when Array
        value.each do |child|
          found = find_id(child)
          return found if found.present?
        end
      end
      nil
    end

    def record_key(params)
      key = params.keys.find { |candidate| candidate.to_s.end_with?('_id') }
      key ? key.to_s : 'id'
    end

    def entity_type(record_key, spoke)
      type = record_key.to_s.delete_suffix('_id')
      type.presence || spoke.to_s.split('_').first || 'record'
    end

    def compact(value, depth = 0)
      case value
      when Hash
        return {} if depth >= 3

        value.each_with_object({}) do |(key, child), result|
          key = key.to_s
          next if key.match?(SENSITIVE_KEY) || key.length > 80

          compacted = compact(child, depth + 1)
          result[key] = compacted unless compacted.nil? || compacted == '' || compacted == {} || compacted == []
        end.first(12).to_h
      when Array
        return [] if depth >= 3

        value.first(3).filter_map do |child|
          compacted = compact(child, depth + 1)
          compacted unless compacted.nil? || compacted == {} || compacted == []
        end
      when String
        value.first(MAX_STRING)
      when Numeric, TrueClass, FalseClass
        value
      when NilClass
        nil
      else
        value.to_s.first(MAX_STRING)
      end
    end
  end
end
