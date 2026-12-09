# Resolves the WhatsApp phone number of the customer behind an incoming message.
# The router exposes this as a reserved spoke variable so API spokes can identify
# the customer without asking for a phone number that Chatwoot already knows.
class Ai::CustomerPhone
  PLACEHOLDERS = %w[customer_phone phone_number whatsapp_phone].freeze
  GROUP_SUFFIX = '@g.us'.freeze
  WHATSAPP_SUFFIXES = %w[@s.whatsapp.net @c.us].freeze
  PHONE_PATTERN = /\A\+?[0-9][0-9\s().-]{6,20}\z/

  SAMPLE = '+60123456789'.freeze
  REFERENCE = /\A\s*\{(#{PLACEHOLDERS.join('|')})\}\s*\z/

  class << self
    # True when a parameter value only points at the customer's phone, e.g. "{customer_phone}".
    def reference?(value)
      value.to_s.match?(REFERENCE)
    end

    def for(message:, conversation:)
      new(message: message, conversation: conversation).value
    end

    # Normalizes a phone number or WhatsApp JID to E.164. Group JIDs are not
    # customer phone numbers and return nil.
    def normalize(value)
      raw = value.to_s.strip.sub(/\Awhatsapp:/i, '')
      return nil if raw.blank? || raw.downcase.end_with?(GROUP_SUFFIX)

      return nil unless phone_like?(raw)

      digits = raw.split('@').first.to_s.split(':').first.gsub(/\D/, '')
      return nil unless digits.length.between?(7, 15)

      "+#{digits}"
    end

    private

    def phone_like?(raw)
      return true if raw.match?(PHONE_PATTERN)

      WHATSAPP_SUFFIXES.any? { |suffix| raw.downcase.end_with?(suffix) }
    end
  end

  def initialize(message:, conversation:)
    @message = message
    @conversation = conversation
  end

  def value
    candidates.filter_map { |candidate| self.class.normalize(candidate) }.first
  end

  private

  def candidates
    [
      sender_phone,
      @conversation&.contact&.phone_number,
      sender_chat_id,
      @conversation&.contact&.identifier,
      @conversation&.contact_inbox&.source_id
    ].compact
  end

  def sender_phone
    sender = @message&.sender
    return unless sender.respond_to?(:phone_number)

    sender.phone_number
  end

  def sender_chat_id
    sender = @message&.sender
    return unless sender.respond_to?(:custom_attributes)

    sender.custom_attributes&.values_at('whatsapp_chat_id', 'evolution_whatsapp_chat_id')&.compact&.first
  end
end
