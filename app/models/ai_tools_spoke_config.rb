# == Schema Information
#
# Table name: ai_tools_spoke_configs
#
#  id                                                    :string(36)       not null, primary key
#  ai_data_request_instruction                           :text
#  ai_intent_instruction                                 :text
#  ai_output_instruction                                 :text
#  api_template                                          :text             not null
#  description                                           :text
#  intent_embedding_digest                               :string
#  is_active                                             :boolean          default(TRUE), not null
#  is_destructive                                        :boolean          default(FALSE), not null
#  name                                                  :string(100)      not null
#  output_template                                       :text
#  parameters                                            :jsonb            not null
#  required_parameters                                   :jsonb            not null
#  response_template                                     :jsonb
#  source                                                :string           default("manual"), not null
#  verified_at                                           :datetime
#  verified_digest                                       :string
#  created_at                                            :datetime
#  updated_at                                            :datetime
#  account_id(Chatwoot tenant account owning this spoke) :bigint           not null
#  import_id                                             :uuid
#
# Indexes
#
#  ai_tools_spoke_configs_account_name_key    (account_id,name) UNIQUE
#  index_ai_tools_spoke_configs_on_import_id  (import_id)
#  index_ai_tools_spoke_configs_on_source     (source)
#
# Foreign Keys
#
#  ai_tools_spoke_configs_account_fk  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...                       (import_id => ai_tools_spoke_imports.id) ON DELETE => cascade
#
class AiToolsSpokeConfig < ApplicationRecord
  self.table_name = 'ai_tools_spoke_configs'
  # 4096 floats per row; only read through Ai::SpokeRanker's SQL.
  self.ignored_columns += %w[intent_embedding]

  EMBEDDED_FIELDS = %w[name description ai_intent_instruction is_active].freeze

  SOURCE_TYPES = %w[manual openapi swagger].freeze

  belongs_to :account
  belongs_to :spoke_import, class_name: 'AiToolsSpokeImport', foreign_key: :import_id,
                            optional: true, inverse_of: :spokes

  after_commit -> { Ai::QaCache.clear!(account_id) }
  after_commit :refresh_intent_embedding, on: %i[create update]

  validates :name, presence: true, length: { maximum: 100 }, uniqueness: { scope: :account_id }
  validates :api_template, presence: true
  validates :is_active, inclusion: { in: [true, false] }
  validates :source, inclusion: { in: SOURCE_TYPES }
  validate :parameters_is_object
  validate :api_template_target_is_public, if: :will_save_change_to_api_template?
  before_validation :force_destructive_for_delete

  scope :active, -> { where(is_active: true) }

  # Digest of what the AI actually calls; editing it invalidates a previous verification.
  def verification_digest
    Digest::SHA256.hexdigest([api_template.to_s, parameters.to_json].join('|'))
  end

  # Spokes imported from OpenAPI/Swagger are trusted and never need verification.
  def verified?
    return true if import_id.present?

    verified_at.present? && verified_digest == verification_digest
  end

  def usable?
    is_active && verified? && (spoke_import.nil? || spoke_import.is_active)
  end

  # active: AI can use it, pending: enabled but not (re)verified, disabled: switched off.
  def status
    return 'disabled' unless is_active && (spoke_import.nil? || spoke_import.is_active)

    verified? ? 'active' : 'pending'
  end

  # Per-import secrets used only when calling this API.
  def auth_vars
    spoke_import&.auth_vars || {}
  end

  def mark_verified!
    update_columns(verified_at: Time.current, verified_digest: verification_digest) # rubocop:disable Rails/SkipsModelValidations
  end

  private

  # A DELETE is always destructive, even if a caller tries to save it as false.
  def force_destructive_for_delete
    method = AiTools::SpokeTemplate.parse(api_template).to_h[:method].to_s.upcase
    self.is_destructive = true if method == "DELETE"
  rescue StandardError
    nil
  end

  def refresh_intent_embedding
    return unless previously_new_record? || (saved_changes.keys & EMBEDDED_FIELDS).any?

    Ai::SpokeEmbedJob.enqueue(account_id) if Ai::SpokeRouting.enabled?(account_id)
  end

  def api_template_target_is_public
    message = AiTools::SpokeUrlGuard.template_error(api_template, account_id: account_id)
    errors.add(:api_template, message) if message
  end

  def parameters_is_object
    errors.add(:parameters, 'must be a JSON object') unless parameters.is_a?(Hash)
  end
end
