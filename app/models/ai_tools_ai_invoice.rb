# == Schema Information
#
# Table name: ai_tools_ai_invoices
#
#  id               :bigint           not null, primary key
#  account_name     :string
#  amount_paid      :decimal(12, 2)   default(0.0), not null
#  billing_email    :string
#  currency         :string           default("USD"), not null
#  due_on           :date
#  emailed_at       :datetime
#  invoice_number   :string           not null
#  issued_on        :date
#  line_items       :jsonb            not null
#  notes            :text
#  package_name     :string
#  package_snapshot :jsonb            not null
#  paid_at          :datetime
#  period_end       :datetime
#  period_start     :datetime
#  status           :string           default("issued"), not null
#  subtotal         :decimal(12, 2)   default(0.0), not null
#  tax_amount       :decimal(12, 2)   default(0.0), not null
#  total            :decimal(12, 2)   default(0.0), not null
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#  account_id       :bigint           not null
#  created_by_id    :bigint
#  cycle_id         :bigint
#
# Indexes
#
#  index_ai_tools_ai_invoices_on_account_id      (account_id)
#  index_ai_tools_ai_invoices_on_cycle_id        (cycle_id)
#  index_ai_tools_ai_invoices_on_invoice_number  (invoice_number) UNIQUE
#  index_ai_tools_ai_invoices_on_status          (status)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (cycle_id => ai_tools_ai_usage_periods.id) ON DELETE => nullify
#
class AiToolsAiInvoice < ApplicationRecord
  self.table_name = 'ai_tools_ai_invoices'

  STATUSES = %w[draft issued paid void].freeze

  belongs_to :account
  belongs_to :cycle, class_name: 'AiToolsAiUsagePeriod', foreign_key: :cycle_id, optional: true
  has_many :payments, class_name: 'AiToolsAiPayment', foreign_key: :invoice_id, dependent: :nullify

  validates :invoice_number, presence: true, uniqueness: true
  validates :status, inclusion: { in: STATUSES }
  validates :currency, presence: true
  validates :total, :subtotal, :tax_amount, :amount_paid, numericality: true

  scope :latest_first, -> { order(created_at: :desc, id: :desc) }
  scope :unpaid, -> { where.not(status: %w[paid void]) }

  def paid?
    status == 'paid' || (total.to_d.positive? && amount_paid.to_d >= total.to_d)
  end

  def balance_due
    [total.to_d - amount_paid.to_d, 0.to_d].max
  end

  def period_label
    return '—' unless period_start && period_end

    "#{period_start.to_date} → #{(period_end - 1.day).to_date}"
  end
end
