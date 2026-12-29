module AiTools
  module Billing
    class PaymentRecorder
      class Error < StandardError; end

      def self.record!(account:, amount:, actor: nil, invoice: nil, cycle_id: nil, method: 'manual', reference: nil,
                       payment_type: 'manual', paid_at: Time.current, notes: nil, currency: SystemCurrency.code, status: 'completed')
        new(account: account, amount: amount, actor: actor, invoice: invoice, cycle_id: cycle_id, method: method,
            reference: reference, payment_type: payment_type, paid_at: paid_at, notes: notes, currency: currency,
            status: status).record!
      end

      def initialize(account:, amount:, actor:, invoice:, cycle_id:, method:, reference:, payment_type:, paid_at:,
                     notes:, currency:, status:)
        @account = account
        @amount = amount.to_d
        @actor = actor
        @invoice = invoice
        @cycle_id = cycle_id
        @method = method.to_s.presence || 'manual'
        @reference = reference.to_s.presence
        @payment_type = payment_type.to_s.presence || 'manual'
        @paid_at = paid_at
        @notes = notes.to_s.presence
        @currency = currency.to_s.presence || SystemCurrency.code
        @status = status.to_s.presence || 'completed'
      end

      def record!
        raise Error, 'Payment type is invalid.' unless AiToolsAiPayment::PAYMENT_TYPES.include?(@payment_type)
        raise Error, 'Payment status is invalid.' unless AiToolsAiPayment::STATUSES.include?(@status)
        raise Error, 'Payment amount cannot be negative.' if @amount.negative?

        payment = ActiveRecord::Base.transaction do
          row = AiToolsAiPayment.create!(
            account_id: @account.id, invoice_id: @invoice&.id, cycle_id: @cycle_id || @invoice&.cycle_id,
            payment_type: @payment_type, amount: @amount, currency: @currency, method: @method,
            reference: @reference, status: @status, paid_at: @paid_at, recorded_by_id: @actor&.id, notes: @notes
          )
          apply_to_invoice!(row) if @invoice && @status == 'completed'
          row
        end
        payment
      end

      private

      def apply_to_invoice!(payment)
        paid = @invoice.amount_paid.to_d + payment.amount.to_d
        attrs = { amount_paid: paid }
        if paid >= @invoice.total.to_d
          attrs[:status] = 'paid' unless @invoice.status == 'void'
          attrs[:paid_at] = payment.paid_at || Time.current
        end
        @invoice.update!(attrs)
      end
    end
  end
end
