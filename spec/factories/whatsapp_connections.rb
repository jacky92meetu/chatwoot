# frozen_string_literal: true

FactoryBot.define do
  factory :whatsapp_connection do
    account
    inbox
    sequence(:external_id) { |n| "evolution-instance-#{n}" }
    status { 'open' }
    phone_number { '+15551234567' }
    metadata { {} }
  end
end
