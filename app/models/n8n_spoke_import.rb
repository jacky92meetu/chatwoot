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
