# == Schema Information
#
# Table name: ai_tools_hub_global_vars(Shared JSON values available to all Hub Router spoke API templates)
#
#  id                                                                     :uuid             not null, primary key
#  description                                                            :text
#  is_active                                                              :boolean          default(TRUE), not null
#  is_secret                                                              :boolean          default(FALSE), not null
#  name(Placeholder name used in API templates, for example URL or TOKEN) :string(100)      not null
#  value(JSON value substituted into spoke API templates)                 :jsonb            not null
#  created_at                                                             :timestamptz      not null
#  updated_at                                                             :timestamptz      not null
#  account_id(Chatwoot tenant account; variables never cross accounts)    :bigint           not null
#
# Indexes
#
#  ai_tools_hub_global_vars_account_name_key  (account_id,name) UNIQUE
#
# Foreign Keys
#
#  ai_tools_hub_global_vars_account_fk  (account_id => accounts.id) ON DELETE => cascade
#
class AiToolsHubGlobalVar < ApplicationRecord
  self.table_name = 'ai_tools_hub_global_vars'

  belongs_to :account

  validates :name,
            presence: true,
            length: { maximum: 100 },
            format: { with: /\A[A-Za-z_][A-Za-z0-9_]*\z/ },
            uniqueness: { scope: :account_id }
  validates :is_secret, :is_active, inclusion: { in: [true, false] }
  validate :value_is_not_null
  validate :url_value_is_public, if: :will_save_change_to_value?

  private

  def url_value_is_public
    return unless value.is_a?(String) && (value.match?(%r{\Ahttps?://}i) || name.to_s.match?(/URL|HOST|ENDPOINT/i))
    return if value.blank? || AiTools::SpokeUrlGuard.allowed?(value, account_id: account_id)

    errors.add(:value, 'targets a blocked address (internal, private or non-http(s) hosts are not allowed)')
  end

  def value_is_not_null
    errors.add(:value, :blank) if value.nil?
  end
end
