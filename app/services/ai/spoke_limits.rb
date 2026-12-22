# Per-account caps for API spoke calls, stored in the `spoke_limits` hub setting by a super admin.
# They bound how much API data is sent, read and passed to the LLM so a large API response cannot inflate AI cost.
module Ai
  class SpokeLimits
    NAME = 'spoke_limits'.freeze
    DEFAULTS = {
      'maxRequestChars' => 10_000,
      'maxResponseKb' => 500,
      'maxLlmInputTokens' => 4_000,
      'maxLlmOutputTokens' => 1_200,
      'maxIntentOutputTokens' => 200
    }.freeze
    RANGES = {
      'maxRequestChars' => 100..200_000,
      'maxResponseKb' => 1..5_000,
      'maxLlmInputTokens' => 200..100_000,
      'maxLlmOutputTokens' => 50..8_000,
      'maxIntentOutputTokens' => 50..1_000
    }.freeze
    CHARS_PER_TOKEN = 4

    class << self
      def for(account_id)
        DEFAULTS.merge(stored(account_id)).to_h { |key, value| [key, clamp(key, value)] }
      end

      def update!(account_id, attrs)
        merged = self.for(account_id).merge(attrs.to_h.stringify_keys.slice(*DEFAULTS.keys))
        clean = merged.to_h { |key, value| [key, clamp(key, value)] }
        row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: NAME)
        row.assign_attributes(default_value: { 'value' => clean }, value: { 'value' => clean }, is_active: true,
                              description: 'Caps on API spoke request/response size and LLM tokens.')
        row.save!
        clean
      end

      def estimate_tokens(text)
        (text.to_s.length / CHARS_PER_TOKEN.to_f).ceil
      end

      # Cuts text to the LLM input token cap. Returns [text, truncated?].
      def truncate_for_llm(text, limits)
        max_chars = limits['maxLlmInputTokens'].to_i * CHARS_PER_TOKEN
        return [text, false] if text.length <= max_chars

        ["#{text.first(max_chars)}\n[... data cut to limit size]", true]
      end

      private

      def stored(account_id)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME)
        value = row && (row.value.presence || row.default_value)
        raw = value.is_a?(Hash) ? value['value'] : nil
        raw.is_a?(Hash) ? raw.slice(*DEFAULTS.keys) : {}
      end

      def clamp(key, value)
        number = value.to_s.strip.empty? ? DEFAULTS[key] : value.to_i
        number.clamp(RANGES[key].min, RANGES[key].max)
      end
    end
  end
end
