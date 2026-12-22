# Per-account switches for narrowing API spokes before the AI picks one, stored in the `spoke_routing` hub setting
# by a super admin: embedding pre-filter, optional reranker, how many candidates to keep and when to skip the LLM.
module Ai
  class SpokeRouting
    NAME = 'spoke_routing'.freeze
    DEFAULT_RERANK_MODEL = 'cohere/rerank-5-fast'.freeze
    BOOLEANS = %w[enabled rerank].freeze
    DEFAULTS = {
      'enabled' => false, 'rerank' => false,
      'candidates' => 10, 'topK' => 4, 'directScore' => 85, 'directMargin' => 30
    }.freeze
    RANGES = {
      'candidates' => 2..30, 'topK' => 1..10, 'directScore' => 50..100, 'directMargin' => 0..100
    }.freeze

    class << self
      def for(account_id)
        DEFAULTS.merge(stored(account_id)).to_h { |key, value| [key, clean(key, value)] }
      end

      def enabled?(account_id)
        self.for(account_id)['enabled']
      end

      def update!(account_id, attrs)
        was_enabled = enabled?(account_id)
        merged = self.for(account_id).merge(attrs.to_h.stringify_keys.slice(*DEFAULTS.keys))
        values = merged.to_h { |key, value| [key, clean(key, value)] }
        row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: NAME)
        row.assign_attributes(default_value: { 'value' => values }, value: { 'value' => values }, is_active: true,
                              description: 'API spoke routing: embedding pre-filter and reranker.')
        row.save!
        Ai::SpokeEmbedJob.enqueue(account_id) if values['enabled'] && !was_enabled
        values
      end

      private

      def stored(account_id)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME)
        value = row && (row.value.presence || row.default_value)
        raw = value.is_a?(Hash) ? value['value'] : nil
        raw.is_a?(Hash) ? raw.slice(*DEFAULTS.keys) : {}
      end

      def clean(key, value)
        return ActiveModel::Type::Boolean.new.cast(value) == true if BOOLEANS.include?(key)

        number = value.to_s.strip.empty? ? DEFAULTS[key] : value.to_i
        number.clamp(RANGES[key].min, RANGES[key].max)
      end
    end
  end
end
