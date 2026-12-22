# == Schema Information
#
# Table name: ai_tools_hub_configs(Database-managed configuration for the AiTools Hub Config workflow)
#
#  id                                                                        :uuid             not null, primary key
#  config_type                                                               :enum             not null
#  default_value(Required fallback JSON used when value is NULL)             :jsonb            not null
#  description                                                               :text
#  is_active                                                                 :boolean          default(TRUE), not null
#  name                                                                      :string(100)      not null
#  value(Optional JSON override; NULL uses default_value)                    :jsonb
#  created_at                                                                :timestamptz      not null
#  updated_at                                                                :timestamptz      not null
#  account_id(Chatwoot tenant account; configuration never crosses accounts) :bigint           not null
#
# Indexes
#
#  ai_tools_hub_configs_account_type_name_key  (account_id,config_type,name) UNIQUE
#
# Foreign Keys
#
#  ai_tools_hub_configs_account_fk  (account_id => accounts.id) ON DELETE => cascade
#
class AiToolsHubConfig < ApplicationRecord
  self.table_name = 'ai_tools_hub_configs'

  CONFIG_TYPES = %w[intent spoke model message instruction report rag_engine setting].freeze

  belongs_to :account

  validates :config_type, inclusion: { in: CONFIG_TYPES }
  validates :name, presence: true, length: { maximum: 100 }, uniqueness: { scope: %i[account_id config_type] }
  validates :is_active, inclusion: { in: [true, false] }
  validate :default_value_is_object
  validate :value_is_object

  private

  def default_value_is_object
    errors.add(:default_value, 'must be a JSON object') unless default_value.is_a?(Hash)
  end

  def value_is_object
    errors.add(:value, 'must be a JSON object') unless value.nil? || value.is_a?(Hash)
  end
end
