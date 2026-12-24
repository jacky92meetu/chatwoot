# == Schema Information
#
# Table name: ai_tools_ai_payments
#
#  id             :bigint           not null, primary key
#  amount         :decimal(12, 2)   default(0.0), not null
#  currency       :string           default("USD"), not null
#  method         :string           default("manual"), not null
#  notes          :text
#  paid_at        :datetime
#  payment_type   :string           default("manual"), not null
#  reference      :string
#  status         :string           default("completed"), not null
#  created_at     :datetime         not null
#  updated_at     :datetime         not null
#  account_id     :bigint           not null
#  cycle_id       :bigint
#  invoice_id     :bigint
#  recorded_by_id :bigint
#
# Indexes
#
#  index_ai_tools_ai_payments_on_account_id    (account_id)
#  index_ai_tools_ai_payments_on_cycle_id      (cycle_id)
#  index_ai_tools_ai_payments_on_invoice_id    (invoice_id)
#  index_ai_tools_ai_payments_on_payment_type  (payment_type)
#  index_ai_tools_ai_payments_on_status        (status)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (cycle_id => ai_tools_ai_usage_periods.id) ON DELETE => nullify
#  fk_rails_...  (invoice_id => ai_tools_ai_invoices.id) ON DELETE => nullify
#
class AiToolsAiPayment < ApplicationRecord
  self.table_name = 'ai_tools_ai_payments'

  PAYMENT_TYPES = %w[package_renewal credit_topup manual extra_credit adjustment].freeze
  STATUSES = %w[pending completed failed refunded void].freeze

  belongs_to :account
  belongs_to :invoice, class_name: 'AiToolsAiInvoice', foreign_key: :invoice_id, optional: true
  belongs_to :cycle, class_name: 'AiToolsAiUsagePeriod', foreign_key: :cycle_id, optional: true

  validates :payment_type, inclusion: { in: PAYMENT_TYPES }
  validates :status, inclusion: { in: STATUSES }
  validates :currency, presence: true
  validates :amount, numericality: { greater_than_or_equal_to: 0 }

  scope :latest_first, -> { order(paid_at: :desc, created_at: :desc, id: :desc) }
end
