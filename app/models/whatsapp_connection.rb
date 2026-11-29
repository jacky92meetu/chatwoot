class WhatsappConnection < ApplicationRecord
  belongs_to :account
  belongs_to :inbox, optional: true

  validates :external_id, presence: true, uniqueness: true
  validates :inbox_id, uniqueness: true, allow_nil: true
  validates :status, presence: true
end
