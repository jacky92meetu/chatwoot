module Ai
  # Runs the production AI hub routing pipeline in a non-persisting dry run.
  # It returns the reply and routing trace for the internal AI playground.
  class HubPlayground
    HISTORY_LIMIT = 20

    def initialize(account:, message:, history: [], pending_spoke: nil, pending_handoff: false, log_gaps: true,
                   skip_intent: false, extra_context: nil, limited: true, customer_phone: nil, session_id: nil,
                   source: nil)
      @account = account
      @source = source.to_s.presence
      @message = message.to_s.strip
      @history = history
      @session_id = session_id.to_s.presence
      @pending_spoke = pending_spoke.to_s.presence
      @pending_handoff = pending_handoff == true || pending_handoff.to_s == 'true'
      @log_gaps = log_gaps
      @skip_intent = skip_intent
      @extra_context = extra_context
      @limited = limited
      @customer_phone = CustomerPhone.normalize(customer_phone) || CustomerPhone.normalize(CustomerPhone::SAMPLE)
    end

    def call
      Ai::Availability.ensure!(@account.id)
      return run_with_optional_source unless @limited

      Ai::PlaygroundLimit.check!(@account.id)
      Ai::ActionCharges.ensure_credits!(@account.id, 'playground')
      (payload, tracker) = Ai::LlmCallTracker.track('playground') { run }
      record_run(tracker)
      Ai::ActionCharges.charge!(@account.id, 'playground')
      payload
    end

    private

    # Non-limited callers (knowledge gap FAQ/draft tests) still tag their LLM calls so the cost
    # report can separate them from live replies without counting them as playground runs.
    def run_with_optional_source
      return run unless @source

      result, = Ai::LlmCallTracker.track(@source) { run }
      result
    end

    # Only replies that really called the LLM count towards the daily limit and the cost report.
    def record_run(tracker)
      return unless tracker.calls.positive?

      AiToolsAiPlaygroundRun.create!(account_id: @account.id, cost_usd: tracker.cost, llm_calls: tracker.calls, cycle_id: AiTools::BillingCycle.current_id(@account.id), created_at: Time.current)
    rescue StandardError => e
      Rails.logger.warn("[Ai::Playground] run not recorded: #{e.message}")
    end

    def run
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      router = HubRouter.new(
        account_id: @account.id,
        conversation_id: "playground-#{SecureRandom.uuid}",
        inbox_id: nil,
        question: @message,
        custom_attributes: { 'pending_handoff' => @pending_handoff },
        history: normalize_history,
        dry_run: true,
        gap_origin: @log_gaps ? 'playground' : nil,
        pending_spoke: @pending_spoke,
        skip_intent: @skip_intent,
        extra_context: @extra_context,
        customer_phone: @customer_phone,
        session_id: @session_id
      )
      result = router.call
      trace = (router.trace || {}).symbolize_keys
      trace[:rag_sources] = Array(trace[:rag_sources]).compact.uniq
      trace[:spoke] = trace[:spoke].presence

      {
        reply: result[:reply].to_s,
        intent: result[:intent].presence || trace[:intent],
        route: trace[:route],
        source: result[:source].presence || trace[:source],
        handoff: result[:handoff] == true,
        pending_spoke: trace[:pending_spoke],
        pending_handoff: next_pending_handoff(result),
        trace: trace,
        latency_ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
      }
    end

    def next_pending_handoff(result)
      return true if result[:set_pending_flag]
      return false if result[:clear_pending_flag]

      @pending_handoff
    end

    def normalize_history
      raw = @history
      raw = raw.to_unsafe_h if raw.respond_to?(:to_unsafe_h)
      raw = raw.values if raw.is_a?(Hash)
      Array(raw).first(HISTORY_LIMIT).filter_map do |entry|
        entry = if entry.respond_to?(:to_unsafe_h)
                  entry.to_unsafe_h
                elsif entry.is_a?(Hash)
                  entry
                elsif entry.respond_to?(:to_h)
                  entry.to_h
                end
        entry = entry.with_indifferent_access if entry.respond_to?(:with_indifferent_access)
        next unless entry.is_a?(Hash)

        role = entry[:role].to_s
        content = entry[:content].to_s.strip
        next unless %w[user assistant].include?(role) && content.present?

        { 'role' => role, 'content' => content.first(2000) }
      end
    end
  end
end
