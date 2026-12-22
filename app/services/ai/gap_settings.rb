# Per-account settings for AI knowledge gap analysis, stored in the `knowledge_gap_ai` hub setting.
module Ai
  class GapSettings
    NAME = 'knowledge_gap_ai'.freeze
    MAX_CHARGE = 1000
    DEFAULTS = {
      'autoFix' => false,
      'model' => '',
      'deepResearch' => false,
      # Legacy fallback only; new values live in Ai::ModelProviders' deep role.
      'deepModel' => '',
      'approveChargeCredits' => 0,
      'fullVerify' => false,
      'maxAnalysesPerDay' => 0,
      'maxAnalysesPerQuestion' => 0,
      'maxFaqTests' => 3,
      'maxSpokeTests' => 5,
      'draftTestSkipIntent' => false,
      'autoApprove' => false,
      'autoApproveMinConfidence' => 80,
      'autoApproveMaxPerDay' => 0,
      'llmKeywordRuleSimilarity' => false
    }.freeze

    class << self
      def for(account_id)
        DEFAULTS.merge(stored(account_id))
      end

      def update!(account_id, attrs)
        clean = sanitize(self.for(account_id).merge(attrs.to_h.stringify_keys.slice(*DEFAULTS.keys)))
        row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: NAME)
        row.assign_attributes(default_value: { 'value' => clean }, value: { 'value' => clean }, is_active: true)
        row.save!
        clean
      end

      # Whole AI credits charged when an admin approves a suggested fix. Blank or 0 means free.
      def charge_credits(settings)
        value = settings['approveChargeCredits'].to_s.strip
        return 0 if value.blank?

        value.to_i.clamp(0, MAX_CHARGE)
      end

      private

      def stored(account_id)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: NAME)
        value = row && (row.value.presence || row.default_value)
        raw = value.is_a?(Hash) ? value['value'] : nil
        raw.is_a?(Hash) ? raw.slice(*DEFAULTS.keys) : {}
      end

      def sanitize(values)
        {
          'autoFix' => bool(values['autoFix']),
          'model' => values['model'].to_s.strip.first(120),
          'deepResearch' => bool(values['deepResearch']),
          'deepModel' => values['deepModel'].to_s.strip.first(120),
          'approveChargeCredits' => charge_credits(values),
          'fullVerify' => bool(values['fullVerify']),
          'maxAnalysesPerDay' => values['maxAnalysesPerDay'].to_i.clamp(0, 10_000),
          'maxAnalysesPerQuestion' => values['maxAnalysesPerQuestion'].to_i.clamp(0, 100),
          'maxFaqTests' => limit(values['maxFaqTests'], 3),
          'maxSpokeTests' => limit(values['maxSpokeTests'], 5),
          'draftTestSkipIntent' => bool(values['draftTestSkipIntent']),
          'autoApprove' => bool(values['autoApprove']),
          'autoApproveMinConfidence' => values['autoApproveMinConfidence'].to_i.clamp(1, 100),
          'autoApproveMaxPerDay' => values['autoApproveMaxPerDay'].to_i.clamp(0, 10_000),
          'llmKeywordRuleSimilarity' => bool(values['llmKeywordRuleSimilarity'])
        }
      end

      # Blank falls back to the default; 0 means unlimited.
      def limit(value, default)
        value.to_s.strip.empty? ? default : value.to_i.clamp(0, 100)
      end

      def bool(value)
        ActiveModel::Type::Boolean.new.cast(value) == true
      end
    end
  end
end
