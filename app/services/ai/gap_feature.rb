# Super admin controls for the knowledge gap fix feature, stored per account.
# The two switches are hub setting rows and default to enabled; disabling `gapFixEnabled` also stops auto fix.
# Model, search and daily cap settings are also writable only from here.
# The deep research model is managed by the `deep` role in Ai::ModelProviders.
# The approve charge lives in Ai::GapSettings (`approveChargeCredits`) but is only writable from here.
class Ai::GapFeature
  FIX = 'gapFixEnabled'.freeze
  AUTO_FIX = 'gapAutoFixEnabled'.freeze
  AUTO_APPROVE = 'gapAutoApproveEnabled'.freeze
  # deepModel is intentionally absent: the deep research model is managed by the
  # deep role in Ai::ModelProviders. GapSettings keeps it only as a legacy fallback.
  ADMIN_SETTING_KEYS = %w[
    model fullVerify deepResearch maxAnalysesPerDay maxAnalysesPerQuestion
    maxFaqTests maxSpokeTests draftTestSkipIntent autoApproveMinConfidence autoApproveMaxPerDay
    llmKeywordRuleSimilarity
  ].freeze

  class InvalidError < StandardError; end

  class << self
    def fix_enabled?(account_id)
      Ai::Availability.enabled?(account_id) && read(account_id, FIX)
    end

    def auto_fix_enabled?(account_id)
      fix_enabled?(account_id) && read(account_id, AUTO_FIX)
    end

    # Hands-off approval is opt-in: off until a super admin turns it on, and it needs auto fix.
    def auto_approve_enabled?(account_id)
      auto_fix_enabled?(account_id) && read(account_id, AUTO_APPROVE, false)
    end

    # Auto fix, switched on by the super admin and by the account admin.
    def auto_fix_active?(account_id)
      auto_fix_enabled?(account_id) && Ai::GapSettings.for(account_id)['autoFix'] == true
    end

    def auto_approve_active?(account_id)
      auto_approve_enabled?(account_id) && auto_fix_active?(account_id) && Ai::GapSettings.for(account_id)['autoApprove'] == true
    end

    def payload(account_id)
      { gap_fix_enabled: fix_enabled?(account_id),
        gap_auto_fix_enabled: read(account_id, AUTO_FIX),
        gap_auto_approve_enabled: read(account_id, AUTO_APPROVE, false),
        approve_charge_credits: Ai::GapSettings.for(account_id)['approveChargeCredits'],
        settings: Ai::GapSettings.for(account_id).slice(*ADMIN_SETTING_KEYS),
        daily_analysis: AiToolsAiUnansweredQuery.daily_analysis_limit(account_id) }
    end

    def update!(account_id, fix_enabled: nil, auto_fix_enabled: nil, auto_approve_enabled: nil, approve_charge_credits: nil, settings: nil)
      validate_charge!(approve_charge_credits)
      save(account_id, FIX, fix_enabled) unless fix_enabled.nil?
      save(account_id, AUTO_FIX, auto_fix_enabled) unless auto_fix_enabled.nil?
      save(account_id, AUTO_APPROVE, auto_approve_enabled) unless auto_approve_enabled.nil?
      Ai::GapSettings.update!(account_id, 'approveChargeCredits' => approve_charge_credits) unless approve_charge_credits.nil?
      Ai::GapSettings.update!(account_id, settings.to_h.stringify_keys.slice(*ADMIN_SETTING_KEYS)) if settings.present?
      payload(account_id)
    end

    private

    def validate_charge!(value)
      return if value.nil? || (value.to_s.strip.match?(/\A\d{0,4}\z/) && value.to_i <= Ai::GapSettings::MAX_CHARGE)

      raise InvalidError, "Approve charge must be a whole number from 0 to #{Ai::GapSettings::MAX_CHARGE}"
    end

    def save(account_id, name, enabled)
      flag = ActiveModel::Type::Boolean.new.cast(enabled) == true
      row = AiToolsHubConfig.find_or_initialize_by(account_id: account_id, config_type: 'setting', name: name)
      config = { 'name' => name, 'type' => 'setting', 'value' => flag }
      row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
    end

    def read(account_id, name, default = true)
      row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'setting', name: name, is_active: true)
      return default unless row

      value = (row.value.presence || row.default_value).to_h.fetch('value', default)
      default ? value != false : value == true
    end
  end
end
