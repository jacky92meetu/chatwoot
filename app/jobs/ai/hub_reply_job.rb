# Enqueues an AI reply for a single incoming customer message, mirroring the old
# ai_tools "Hub Router" webhook. Runs on the dedicated ai_high queue.
class Ai::HubReplyJob < ApplicationJob
  queue_as :ai_high
  MAX_RATE_LIMIT_ATTEMPTS = 6
  CONVERSATION_LOCK_TTL = 120

  class ConversationBusyError < StandardError; end

  retry_on ConversationBusyError, wait: 2.seconds, attempts: 20

  retry_on Ai::OpenRouter::RateLimitError, wait: 10.seconds, attempts: MAX_RATE_LIMIT_ATTEMPTS do |job, _error|
    job.send(:handle_error, job.arguments[0], job.arguments[1], job.arguments[3])
  end

  retry_on Ai::OpenRouter::TransientError, wait: 10.seconds, attempts: MAX_RATE_LIMIT_ATTEMPTS do |job, _error|
    job.send(:handle_error, job.arguments[0], job.arguments[1], job.arguments[3])
  end

  # rubocop:disable Metrics/ParameterLists
  def perform(account_id, conversation_id, inbox_id, question, custom_attributes = {}, source_message_id = nil,
              customer_phone = nil)
    return if skip_if_account_suspended(account_id)
    return if skip_if_ai_disabled(account_id)

    log_job_time(account_id, conversation_id, source_message_id) do
      with_conversation_lock(account_id, conversation_id) do
        cfg = Ai::HubConfig.load(account_id)
        chatwoot_client = Ai::ChatwootClient.new(base_url: cfg.dig(:tenant, :chatwoot_base_url),
                                                 bot_token: cfg.dig(:tenant, :bot_api_token),
                                                 agent_token: cfg.dig(:tenant, :agent_api_token))
        Ai::TypingIndicator.with_typing(account_id: account_id, conversation_id: conversation_id,
                                        chatwoot_client: chatwoot_client) do
          Ai::HubRouter.new(account_id: account_id, conversation_id: conversation_id,
                            inbox_id: inbox_id, question: question,
                            custom_attributes: custom_attributes, source_message_id: source_message_id,
                            customer_phone: customer_phone, cfg: cfg).call
        end
      end
    end
  rescue ConversationBusyError
    raise
  rescue Ai::OpenRouter::RateLimitError, Ai::OpenRouter::TransientError => e
    Rails.logger.warn("[Ai::HubReplyJob] account #{account_id} conv #{conversation_id}: transient #{e.class}: #{e.message}")
    raise
  rescue StandardError => e
    Rails.logger.error("[Ai::HubReplyJob] account #{account_id} conv #{conversation_id}: #{e.class}: #{e.message}")
    handle_error(account_id, conversation_id, question)
  end
  # rubocop:enable Metrics/ParameterLists

  def retry_job(options = {})
    error = options[:error]
    retry_after = error.respond_to?(:retry_after) ? error.retry_after.to_f : 0
    wait = retry_after.positive? ? [retry_after, 300].min.seconds : 10.seconds
    super(options.merge(wait: wait))
  end

  private

  # Queue wait plus the whole job, including the typing indicator that HubRouter's step timings don't cover.
  def log_job_time(account_id, conversation_id, source_message_id)
    queued_ms = enqueued_at && ((Time.current - enqueued_at) * 1000).round
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    job_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
    Rails.logger.info("[Ai::Timing] account=#{account_id} conv=#{conversation_id} message=#{source_message_id || '-'} " \
                      "queued_ms=#{queued_ms || '-'} job_ms=#{job_ms}")
  end

  # Serializes replies for one conversation so rapid inbound messages do not race
  # each other or multiply concurrent LLM calls for the same customer.
  def with_conversation_lock(account_id, conversation_id)
    key = "alfred:ai:reply_lock:#{account_id}:#{conversation_id}"
    token = SecureRandom.uuid
    acquired = begin
      Redis::Alfred.set(key, token, nx: true, ex: CONVERSATION_LOCK_TTL)
    rescue StandardError => e
      Rails.logger.warn("[Ai::HubReplyJob] conversation lock unavailable: #{e.class}: #{e.message}")
      :unavailable
    end
    return yield if acquired == :unavailable
    raise ConversationBusyError, "Conversation #{conversation_id} is already processing" unless acquired

    begin
      yield
    ensure
      begin
        Redis::Alfred.delete_if_equals(key, token)
      rescue StandardError => e
        Rails.logger.warn("[Ai::HubReplyJob] conversation lock release failed: #{e.class}: #{e.message}")
      end
    end
  end

  # Mirrors the ai_tools "On workflow error" path: handoff message + open the conversation.
  def handle_error(account_id, conversation_id, question)
    cfg = Ai::HubConfig.load(account_id)
    client = Ai::ChatwootClient.new(base_url: cfg[:tenant][:chatwoot_base_url],
                                    bot_token: cfg[:tenant][:bot_api_token],
                                    agent_token: cfg[:tenant][:agent_api_token])
    ai_only = cfg[:settings]['handoffEnabled'] == false
    msg = cfg[:messages]['handoff']
    reply = msg.is_a?(String) ? msg : (msg.is_a?(Hash) ? (msg[detect_lang(question)] || msg['en']) : nil)
    reply = 'Sorry, something went wrong on our end. Please try again in a moment.' if ai_only
    reply = reply.presence || "Sorry, something went wrong on our end. I've passed your message to our team and someone will reply to you shortly."
    reply = Ai::HubConfig.reply_with_show_name(reply, cfg)
    client.send_message(account_id, conversation_id, reply, private: false)
    client.toggle_status(account_id, conversation_id, 'open') unless ai_only
  rescue StandardError => e
    Rails.logger.error("[Ai::HubReplyJob] error handling failed: #{e.class}: #{e.message}")
  end

  def detect_lang(text)
    return 'zh' if text.to_s =~ /[\u4e00-\u9fff]/

    text.to_s =~ Ai::HubRouter::MS_REGEX ? 'ms' : 'en'
  end
end
