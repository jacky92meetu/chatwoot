# == Schema Information
#
# Table name: n8n_spoke_imports
#
#  id             :uuid             not null, primary key
#  is_active      :boolean          default(TRUE), not null
#  last_error     :text
#  last_synced_at :datetime
#  name           :string           not null
#  spec_type      :string           default("openapi"), not null
#  url            :text             not null
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  account_id     :bigint           not null
#
# Indexes
#
#  index_n8n_spoke_imports_on_account_id           (account_id)
#  index_n8n_spoke_imports_on_account_id_and_name  (account_id,name) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#
class N8nSpokeImport < ApplicationRecord
  self.table_name = 'n8n_spoke_imports'

  belongs_to :account
  has_many :spokes, class_name: 'N8nSpokeConfig', foreign_key: :import_id,
                    dependent: :destroy, inverse_of: :spoke_import

  validates :name, presence: true, length: { maximum: 100 }, uniqueness: { scope: :account_id }
  validates :url, presence: true
  validates :spec_type, inclusion: { in: %w[openapi swagger] }
  validates :is_active, inclusion: { in: [true, false] }
  validate :url_is_public

  private

  def url_is_public
    return if url.blank? || N8n::SpokeUrlGuard.allowed?(url, account_id: account_id)

    errors.add(:url, 'must be a public http(s) URL')
  end
end
