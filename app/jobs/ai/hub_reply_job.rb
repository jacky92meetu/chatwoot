# Enqueues an AI reply for a single incoming customer message, mirroring the old
# n8n "Hub Router" webhook. Runs on the dedicated ai_high queue.
class Ai::HubReplyJob < ApplicationJob
  queue_as :ai_high

  # rubocop:disable Metrics/ParameterLists
  def perform(account_id, conversation_id, inbox_id, question, custom_attributes = {}, source_message_id = nil,
              customer_phone = nil)
    return if skip_if_account_suspended(account_id)

    Ai::HubRouter.new(account_id: account_id, conversation_id: conversation_id,
                      inbox_id: inbox_id, question: question,
                      custom_attributes: custom_attributes, source_message_id: source_message_id,
                      customer_phone: customer_phone).call
  rescue StandardError => e
    Rails.logger.error("[Ai::HubReplyJob] account #{account_id} conv #{conversation_id}: #{e.class}: #{e.message}")
    handle_error(account_id, conversation_id, question)
  end
  # rubocop:enable Metrics/ParameterLists

  private

  # Mirrors the n8n "On workflow error" path: handoff message + open the conversation.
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
