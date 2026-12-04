# Remembers that a conversation was activated by the required keyword so
# follow-up messages can continue without repeating it.
class Ai::ReplySession
  KEY_PREFIX = 'ai-reply-session'.freeze
  TTL = 30.minutes.to_i

  def initialize(conversation)
    @conversation = conversation
  end

  def active?
    return false unless @conversation

    !!::Redis::Alfred.exists?(key)
  rescue StandardError => e
    Rails.logger.warn("[Ai::ReplySession] could not read session: #{e.class}: #{e.message}")
    false
  end

  def activate!
    return false unless @conversation

    ::Redis::Alfred.set(key, true, ex: TTL)
    true
  rescue StandardError => e
    Rails.logger.warn("[Ai::ReplySession] could not activate session: #{e.class}: #{e.message}")
    false
  end

  def self.clear_for_account!(account_id)
    ::Redis::Alfred.scan_each(match: "#{KEY_PREFIX}:#{account_id}:*") do |key|
      ::Redis::Alfred.delete(key)
    end
  rescue StandardError => e
    Rails.logger.warn("[Ai::ReplySession] could not clear sessions for account #{account_id}: #{e.class}: #{e.message}")
  end

  private

  def key
    "#{KEY_PREFIX}:#{@conversation.account_id}:#{@conversation.id}"
  end
end
