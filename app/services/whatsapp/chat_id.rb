# Normalizes WhatsApp chat identifiers used by Evolution: direct JIDs, LIDs and groups.
module Whatsapp
  module ChatId
    module_function

    def normalize(value)
      raw = value.to_s.strip
      return raw.downcase if raw.end_with?('@g.us')

      raw.split('@').first.to_s.split(':').first.to_s.gsub(/\D/, '')
    end

    def group?(value)
      value.to_s.end_with?('@g.us')
    end
  end
end
