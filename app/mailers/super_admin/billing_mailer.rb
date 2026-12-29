class SuperAdmin::BillingMailer < ActionMailer::Base
  default from: proc { ENV.fetch('MAILER_SENDER_EMAIL', 'Chatwoot <accounts@chatwoot.com>') }
  layout false

  def invoice(invoice, to:)
    @invoice = invoice
    @account = invoice.account
    mail(to: to, subject: "Invoice #{invoice.invoice_number} - #{invoice.account_name}")
  end
end
