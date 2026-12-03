# == Schema Information
#
# Table name: whatsapp_connection_events
#
#  id                     :bigint           not null, primary key
#  event                  :string           not null
#  status                 :string
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  account_id             :bigint           not null
#  inbox_id               :bigint           not null
#  whatsapp_connection_id :bigint
#
# Indexes
#
#  idx_on_whatsapp_connection_id_created_at_95a9a4a0a5            (whatsapp_connection_id,created_at)
#  index_whatsapp_connection_events_on_account_id_and_created_at  (account_id,created_at)
#  index_whatsapp_connection_events_on_inbox_id_and_created_at    (inbox_id,created_at)
#
class WhatsappConnectionEvent < ApplicationRecord
  belongs_to :account
  belongs_to :inbox
  belongs_to :whatsapp_connection, optional: true

  validates :event, presence: true

  def push_event_data
    as_json(only: %i[id inbox_id whatsapp_connection_id event status created_at])
  end
end
