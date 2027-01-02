# RAG knowledge sources (website, URL or uploaded file) for one account. The JSON config lives in
# `value` (override) / `default_value`. `hub_config_id` on the rag file, reindex page and reindex
# usage tables is a legacy column name; it references this table.
# == Schema Information
#
# Table name: ai_tools_rag_sources
#
#  id            :uuid             not null, primary key
#  default_value :jsonb            not null
#  description   :text
#  is_active     :boolean          default(TRUE), not null
#  name          :string(100)      not null
#  value         :jsonb
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  account_id    :bigint           not null
#
# Indexes
#
#  index_ai_tools_rag_sources_on_account_id_and_name  (account_id,name) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class AiToolsRagSource < ApplicationRecord
  self.table_name = 'ai_tools_rag_sources'

  SOURCE_TYPES = %w[website url file].freeze

  belongs_to :account
  has_one :rag_file, class_name: 'AiToolsRagFile', foreign_key: :hub_config_id,
                     dependent: :destroy, inverse_of: :hub_config
  # Upload rows outlive the source so they keep counting toward the daily re-index limit.
  has_many :rag_uploads, class_name: 'AiToolsRagUpload', foreign_key: :source_id,
                         dependent: :nullify, inverse_of: :source
  before_destroy(prepend: true) { rag_uploads.update_all(raw_content: nil) }

  validates :name, presence: true, length: { maximum: 100 }, uniqueness: { scope: :account_id }
  validates :is_active, inclusion: { in: [true, false] }
  validate :default_value_is_object
  validate :value_is_object
  validate :source_is_valid

  def config
    value.presence || default_value
  end

  private

  def source_is_valid
    [default_value, value].each do |config|
      next unless config.is_a?(Hash)
      next if config.blank?

      type = config['source_type'].presence || 'website'
      unless SOURCE_TYPES.include?(type)
        errors.add(:base, "RAG source type must be one of #{SOURCE_TYPES.join(', ')}")
        break
      end
      next if type == 'file'

      unless AiTools::SpokeUrlGuard.allowed?(config['url'].to_s, account_id: account_id, use_allowlist: false)
        errors.add(:base, 'Source URL must be a public http(s) address')
        break
      end
    end
  end

  def default_value_is_object
    errors.add(:default_value, 'must be a JSON object') unless default_value.is_a?(Hash)
  end

  def value_is_object
    errors.add(:value, 'must be a JSON object') unless value.nil? || value.is_a?(Hash)
  end
end
