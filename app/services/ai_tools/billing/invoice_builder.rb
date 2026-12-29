module AiTools
  module Billing
    class InvoiceBuilder
      class Error < StandardError; end

      def self.create!(account:, line_items:, actor: nil, cycle_id: nil, package: nil, period_start: nil, period_end: nil,
                       status: 'issued', paid: false, payment_method: 'manual', payment_reference: nil, payment_type: 'manual',
                       notes: nil, currency: SystemCurrency.code, tax_amount: 0, billing_email: nil, issued_on: nil)
        items = normalize_items(line_items)
        raise Error, 'At least one invoice line item is required.' if items.empty?

        package ||= AiTools::PackageCatalog.package_for(account.id)
        cycle_id ||= AiTools::BillingCycle.current_id(account.id)
        subtotal = items.sum { |item| item['amount'].to_d }
        tax = tax_amount.to_d
        total = subtotal + tax
        invoice = nil
        ActiveRecord::Base.transaction do
          invoice = AiToolsAiInvoice.create!(
            account_id: account.id, cycle_id: cycle_id, invoice_number: next_number,
            status: status, currency: currency.to_s.presence || SystemCurrency.code, account_name: account.name,
            billing_email: billing_email.to_s.presence || billing_email_for(account),
            package_name: package&.name, package_snapshot: package_snapshot(package),
            line_items: items, subtotal: subtotal, tax_amount: tax, total: total,
            period_start: period_start, period_end: period_end, issued_on: issued_on || Time.current.to_date,
            due_on: (issued_on || Time.current.to_date) + 14.days, notes: notes.to_s.presence,
            created_by_id: actor&.id
          )
          if paid
            PaymentRecorder.record!(
              account: account, invoice: invoice, amount: total, actor: actor, cycle_id: cycle_id,
              method: payment_method, reference: payment_reference, payment_type: payment_type,
              notes: notes, currency: invoice.currency, status: 'completed'
            )
          elsif total.to_d.zero?
            invoice.update!(status: 'paid', paid_at: Time.current)
          end
        end
        invoice.reload
      end

      def self.normalize_items(line_items)
        Array(line_items).map do |item|
          data = item.respond_to?(:to_h) ? item.to_h.stringify_keys : {}
          quantity = data['quantity'].to_i.positive? ? data['quantity'].to_i : 1
          unit_price = data['unit_price'].to_d
          amount = data['amount'].present? ? data['amount'].to_d : unit_price * quantity
          { 'description' => data['description'].to_s.presence || 'AI package', 'quantity' => quantity,
            'unit_price' => unit_price.round(2).to_f, 'amount' => amount.round(2).to_f }
        end
      end

      def self.package_snapshot(package)
        return {} unless package

        package.as_json(only: %i[id name slug price])
      end

      def self.billing_email_for(account)
        AccountUser.where(account_id: account.id, role: :administrator).includes(:user).order(:id).filter_map { |admin| admin.user&.email }.first
      end

      def self.next_number
        prefix = "INV-#{Time.current.strftime('%Y%m')}-"
        last = AiToolsAiInvoice.where('invoice_number LIKE ?', "#{prefix}%").order(:invoice_number).last
        sequence = last ? last.invoice_number.split('-').last.to_i + 1 : 1
        format('%s%05d', prefix, sequence)
      end
    end
  end
end
