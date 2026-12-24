module AiTools
  module Billing
    class TopUp
      class Error < StandardError; end

      def self.call(account:, credits:, amount:, actor:, method: 'manual', reference: nil, notes: nil,
                    billing_email: nil, paid: true)
        new(account: account, credits: credits, amount: amount, actor: actor, method: method, reference: reference,
            notes: notes, billing_email: billing_email, paid: paid).call
      end

      def initialize(account:, credits:, amount:, actor:, method:, reference:, notes:, billing_email:, paid:)
        @account = account
        @credits = credits.to_i
        @amount = amount.to_d
        @actor = actor
        @method = method
        @reference = reference
        @notes = notes
        @billing_email = billing_email
        @paid = paid
      end

      def call
        raise Error, 'Credits must be a positive whole number.' unless @credits.positive?
        raise Error, 'Amount cannot be negative.' if @amount.negative?

        balance = AiTools::AiQuota.add_credits!(
          @account.id, amount: @credits, actor_id: @actor&.id,
                       note: @notes.presence || "Credit top-up (+#{@credits} credits)"
        )
        cycle = AiTools::BillingCycle.current(@account.id)
        invoice = InvoiceBuilder.create!(
          account: @account, actor: @actor, cycle_id: cycle&.id,
          line_items: [{ description: "#{@credits} extra AI credits", quantity: 1,
                         unit_price: @amount, amount: @amount }],
          period_start: cycle&.period_start, period_end: cycle&.period_end,
          paid: @paid && @amount.positive?, payment_type: 'credit_topup', payment_method: @method,
          payment_reference: @reference, notes: @notes, billing_email: @billing_email
        )
        { balance: balance, invoice: invoice }
      end
    end
  end
end
