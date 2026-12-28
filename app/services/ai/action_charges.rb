# Per-account credit prices for admin-triggered AI actions. 0 means free.
module Ai
  class ActionCharges
    NAME = 'aiActionCharges'.freeze
    MAX = 1000
    DEFAULTS = {
      'spoke_describe' => 0,
      'gap_suggest' => 0,
      'gap_faq_test' => 0,
      'gap_draft_test' => 0,
      'playground' => 0,
      'reply_suggestion' => 0
    }.freeze
    LABELS = {
      'spoke_describe' => 'API spoke "Generate with AI"',
      'gap_suggest' => 'Knowledge gap "Suggest a fix with AI"',
      'gap_faq_test' => 'Knowledge gap FAQ test',
      'gap_draft_test' => 'Knowledge gap draft test',
      'playground' => 'AI Playground reply',
      'reply_suggestion' => 'AI reply suggestion (conversation)'
    }.freeze

    class InvalidError < StandardError; end
    class InsufficientCreditsError < StandardError; end

    class << self
      def charges_for(account_id)
        DEFAULTS.merge(stored(account_id).slice(*DEFAULTS.keys))
      end

      def amount_for(account_id, action)
        charges_for(account_id)[action.to_s].to_i.clamp(0, MAX)
      end

      def update!(account_id, attrs)
        input = (attrs.respond_to?(:to_unsafe_h) ? attrs.to_unsafe_h : attrs.to_h).stringify_keys
        merged = charges_for(account_id).merge(input.slice(*DEFAULTS.keys))
        cleaned = merged.transform_values { |value| validate_value(value) }
        write!(account_id, cleaned)
        payload(account_id)
      end

      def payload(account_id)
        { charges: charges_for(account_id), labels: LABELS }
      end

      def ensure_credits!(account_id, action = nil, amount: nil)
        amount ||= amount_for(account_id, action)
        return unless AiTools::AiQuota.active?(account_id)

        status = AiTools::AiQuota.status(account_id)
        return if status[:unlimited]

        remaining = status[:remaining]
        if amount.positive?
          return if !remaining.nil? && remaining >= amount

          raise InsufficientCreditsError,
                "Not enough AI credits for this action (#{amount} required). Please top up AI credits and try again."
        end

        return if !remaining.nil? && remaining > 0

        raise InsufficientCreditsError, 'Not enough AI credits to run this action. Please top up AI credits and try again.'
      end

      def charge!(account_id, action, reference: nil, reason: 'ai_action_charge')
        amount = amount_for(account_id, action)
        return 0 if amount.zero? || !AiTools::AiQuota.active?(account_id)

        # The reference is only logged: the quota dedupes by reference, and every run of an action must be billed.
        result = AiTools::AiQuota.consume!(account_id, amount: amount, reason: reason)
        raise InsufficientCreditsError, "Not enough AI credits for this action (#{amount} required)." unless result[:ok]

        record_charge!(account_id, action, amount, result[:mode], reference, cycle_id: result[:cycle_id] || AiTools::BillingCycle.current_id(account_id))
        amount
      end

      def record_charge!(account_id, action, credits, mode, reference = nil, cycle_id: nil)
        reference_type, reference_id = reference_values(reference)
        AiToolsAiActionCharge.create!(
          account_id: account_id, action: action.to_s, credits: credits.to_i,
          mode: mode.presence || AiTools::AiQuota.mode_for(account_id),
          reference_type: reference_type, reference_id: reference_id,
          cycle_id: cycle_id || AiTools::BillingCycle.current_id(account_id), created_at: Time.current
        )
      rescue StandardError => e
        Rails.logger.warn("[Ai::ActionCharges] charge not recorded: #{e.class}: #{e.message}")
      end

      private

      def reference_values(reference)
        return [nil, nil] if reference.blank?

        data = reference.respond_to?(:to_h) ? reference.to_h.symbolize_keys : {}
        [data[:type], data[:id]]
      end

      def stored(account_id)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME)
        value = row && (row.value.presence || row.default_value)
        raw = value.is_a?(Hash) ? value['value'] : nil
        raw.is_a?(Hash) ? raw : {}
      end

      def validate_value(value)
        return 0 if value.nil? || value.to_s.strip.empty?

        number = value.to_s.strip.match?(/\A\d+\z/) ? value.to_i : -1
        raise InvalidError, "AI action charge must be a whole number from 0 to #{MAX}" unless number.between?(0, MAX)

        number
      end

      def write!(account_id, values)
        row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: NAME)
        config = { 'name' => NAME, 'type' => 'setting', 'value' => values }
        row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
      end
    end
  end
end
