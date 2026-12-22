# == Schema Information
#
# Table name: ai_tools_spoke_imports
#
#  id                   :uuid             not null, primary key
#  auth_body_template   :text
#  auth_global_var_name :string
#  auth_token           :text
#  auth_name            :string
#  auth_prefix          :string
#  auth_type            :string           default("none"), not null
#  auto_describe        :boolean          default(FALSE), not null
#  is_active            :boolean          default(TRUE), not null
#  last_error           :text
#  last_synced_at       :datetime
#  name                 :string           not null
#  spec_type            :string           default("openapi"), not null
#  url                  :text             not null
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#  account_id           :bigint           not null
#
# Indexes
#
#  index_ai_tools_spoke_imports_on_account_id           (account_id)
#  index_ai_tools_spoke_imports_on_account_id_and_name  (account_id,name) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class AiToolsSpokeImport < ApplicationRecord
  self.table_name = 'ai_tools_spoke_imports'

  AUTH_TYPES = %w[none header query body].freeze
  VARIABLE_NAME = /\A[A-Za-z_][A-Za-z0-9_]*\z/

  encrypts :auth_token if Chatwoot.encryption_configured?

  belongs_to :account
  has_many :spokes, class_name: 'AiToolsSpokeConfig', foreign_key: :import_id,
                    dependent: :destroy, inverse_of: :spoke_import

  validates :name, presence: true, length: { maximum: 100 }, uniqueness: { scope: :account_id }
  validates :url, presence: true
  validates :spec_type, inclusion: { in: %w[openapi swagger] }
  validates :is_active, inclusion: { in: [true, false] }
  validates :auth_type, inclusion: { in: AUTH_TYPES }
  validates :auth_global_var_name, allow_blank: true, format: { with: VARIABLE_NAME }, length: { maximum: 100 }
  validate :url_is_public
  validate :auth_configuration

  def auth_enabled?
    auth_type.present? && auth_type != 'none'
  end

  # pending: never synced or the last sync failed. active: the last sync succeeded.
  # disabled: the import URL itself is switched off.
  def status
    return 'disabled' unless is_active
    return 'pending' if last_synced_at.blank? || last_error.present?

    'active'
  end

  def token_configured?
    auth_enabled? && auth_token.present?
  end

  # Placeholder values only this import's APIs can see; they never touch the shared global variables.
  def auth_vars
    return {} unless token_configured? && auth_global_var_name.present?

    { auth_global_var_name => auth_token }
  end

  def auth_placeholder
    auth_global_var_name.present? ? "{#{auth_global_var_name}}" : nil
  end

  private

  def auth_configuration
    return unless auth_enabled?

    errors.add(:auth_name, 'is required for header or query authentication') if
      %w[header query].include?(auth_type) && auth_name.blank?
    errors.add(:auth_body_template, 'is required for body authentication') if
      auth_type == 'body' && auth_body_template.blank?
  end

  def url_is_public
    return if url.blank? || AiTools::SpokeUrlGuard.allowed?(url, account_id: account_id)

    errors.add(:url, 'must be a public http(s) URL')
  end
end
