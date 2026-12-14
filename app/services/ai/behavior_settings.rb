# Per-account AI reply / handoff behaviour settings stored as individual hub setting rows.
module Ai
  class BehaviorSettings
    DEFAULTS = {
      'maxAnswerChars' => 5000,
      'maxAnswerTokens' => 1200,
      'showAiDisclaimer' => false,
      'confirmBeforeHandoff' => true,
      'handoffWhenAgentOnline' => true
    }.freeze
    BOOLEAN_KEYS = %w[showAiDisclaimer confirmBeforeHandoff handoffWhenAgentOnline].freeze
    INTEGER_RANGES = {
      'maxAnswerChars' => [100, 200_000],
      'maxAnswerTokens' => [50, 8_000]
    }.freeze

    class InvalidError < StandardError; end

    class << self
      def payload(account_id)
        { behavior: settings_for(account_id) }
      end

      def settings_for(account_id)
        DEFAULTS.merge(DEFAULTS.keys.to_h do |key|
          value = HubSettingStore.effective_value(account_id, key, default: DEFAULTS[key])
          cast = BOOLEAN_KEYS.include?(key) ? ActiveModel::Type::Boolean.new.cast(value) == true : value.to_i
          [key, cast]
        end)
      end

      def update!(account_id, attrs)
        input = (attrs.respond_to?(:to_unsafe_h) ? attrs.to_unsafe_h : attrs.to_h).stringify_keys.slice(*DEFAULTS.keys)
        raise InvalidError, 'No behaviour settings supplied.' if input.empty?

        values = validate!(input)
        values.each do |key, value|
          HubSettingStore.write_value!(account_id, key, value)
        end
        payload(account_id)
      end

      private

      def validate!(input)
        input.to_h do |key, value|
          if BOOLEAN_KEYS.include?(key)
            [key, ActiveModel::Type::Boolean.new.cast(value) == true]
          else
            min, max = INTEGER_RANGES.fetch(key)
            parsed = value.to_s.strip.match?(/\A\d+\z/) ? value.to_i : -1
            raise InvalidError, "#{key} must be a whole number from #{min} to #{max}." unless parsed.between?(min, max)

            [key, parsed]
          end
        end
      end
    end
  end
end