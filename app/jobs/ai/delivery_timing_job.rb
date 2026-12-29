# Logs the end-to-end time of an AI reply, from the customer's WhatsApp message until Evolution API
# has sent the reply. Evolution only answers Chatwoot's webhook call after sending, so that moment is
# the send time.
class Ai::DeliveryTimingJob < ApplicationJob
  queue_as :low

  # Called after every API inbox webhook delivery, so it must never raise: that would redeliver the message.
  def self.track(payload)
    return unless payload[:event] == 'message_created'
    return if payload[:content_attributes].to_h.stringify_keys['ai_source_message_id'].blank?

    perform_later(payload[:id], Time.current.to_f)
  rescue StandardError => e
    Rails.logger.warn("[Ai::DeliveryTimingJob] not tracked: #{e.class}: #{e.message}")
  end

  def perform(reply_id, delivered_at)
    reply = Message.find_by(id: reply_id)
    source = reply && reply.conversation.messages.find_by(id: reply.content_attributes['ai_source_message_id'])
    instance = source && reply.inbox.channel.try(:webhook_url).to_s[%r{/chatwoot/webhook/([^/?]+)}, 1]
    return unless instance

    log_timing(reply, source, CGI.unescape(instance), Time.zone.at(delivered_at))
  rescue Whatsapp::EvolutionClient::Error => e
    Rails.logger.warn("[Ai::DeliveryTimingJob] message #{reply_id}: #{e.message}")
  end

  private

  def log_timing(reply, source, instance, delivered_at)
    fields = { account: reply.account_id, conv: reply.conversation.display_id, message: source.id, reply: reply.id,
               ai_reply_ms: milliseconds(source.created_at, reply.created_at) }
    fields.merge!(whatsapp_fields(reply, source, instance, delivered_at))

    Rails.logger.info("[Ai::Timing] #{fields.map { |name, value| "#{name}=#{value}" }.join(' ')}")
  end

  def whatsapp_fields(reply, source, instance, delivered_at)
    records = Whatsapp::EvolutionClient.new.find_messages(instance, from: source.created_at - 2.minutes, to: delivered_at + 2.seconds)
    inbound = records.find { |record| record.dig('key', 'id') == source.source_id.to_s.delete_prefix('WAID:') }
    return { whatsapp_send: 'not_confirmed' } unless inbound && sent?(records, inbound, reply, delivered_at)

    received_at = Time.zone.at(inbound['messageTimestamp'].to_i)
    { whatsapp_in_ms: milliseconds(received_at, source.created_at),
      whatsapp_out_ms: milliseconds(reply.created_at, delivered_at),
      end_to_end_ms: milliseconds(received_at, delivered_at) }
  end

  # Evolution answers the webhook successfully even when sending fails, so look for the sent message.
  def sent?(records, inbound, reply, delivered_at)
    window = reply.created_at.to_i..(delivered_at.to_i + 1)
    records.any? do |record|
      record != inbound && record['source'] == 'web' && record.dig('key', 'fromMe').to_s == 'true' &&
        record.dig('key', 'remoteJid') == inbound.dig('key', 'remoteJid') && window.cover?(record['messageTimestamp'].to_i)
    end
  end

  # WhatsApp timestamps are whole seconds, so never report a negative duration.
  def milliseconds(from, to)
    [((to - from) * 1000).round, 0].max
  end
end
