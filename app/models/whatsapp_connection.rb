class WhatsappConnection < ApplicationRecord
  belongs_to :account
  belongs_to :inbox, optional: true

  validates :external_id, presence: true, uniqueness: true
  validates :inbox_id, uniqueness: true, allow_nil: true
  validates :status, presence: true

  after_commit :invalidate_inbox_cache, on: [:create, :update, :destroy]

  private

  def invalidate_inbox_cache
    inbox&.update_account_cache
  end
end
