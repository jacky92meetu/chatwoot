class SuperAdmin::BillingController < SuperAdmin::ApplicationController
  before_action :set_invoice, only: %i[show print email mark_paid void]
  before_action :set_account, only: %i[renew topup]

  def index
    @filters = { q: params[:q].to_s.strip, status: params[:status].to_s,
                 account_id: params[:account_id].to_i, cycle_id: params[:cycle_id].to_i }
    @packages = AiTools::PackageCatalog.packages
    accounts = Account.order(:name, :id)
    accounts = accounts.where('name ILIKE ?', "%#{@filters[:q]}%") if @filters[:q].present?
    @account_rows = accounts.map { |account| account_billing_row(account) }
    @invoices = filtered_invoices
    @payments = filtered_payments
    @credit_history = filtered_credit_history
    @cycles = AiToolsAiUsagePeriod.active_first.limit(200)
    @selected_cycle = @filters[:cycle_id].positive? ? AiToolsAiUsagePeriod.find_by(id: @filters[:cycle_id]) : nil
  end

  def show
    @payments = @invoice.payments.order(paid_at: :desc, id: :desc)
    @cycle = @invoice.cycle
  end

  def print
    render layout: false
  end

  def email
    recipient = params[:email].to_s.strip.presence || @invoice.billing_email.presence
    recipient ||= AiTools::Billing::InvoiceBuilder.billing_email_for(@invoice.account)
    return redirect_to(super_admin_billing_invoice_path(@invoice), alert: 'No recipient email address is configured.') if recipient.blank?

    SuperAdmin::BillingMailer.invoice(@invoice, to: recipient).deliver_now
    @invoice.update!(emailed_at: Time.current)
    redirect_to super_admin_billing_invoice_path(@invoice), notice: "Invoice emailed to #{recipient}."
  rescue StandardError => e
    Rails.logger.error("[SuperAdmin::BillingController] email failed invoice=#{@invoice.id}: #{e.class}: #{e.message}")
    redirect_to super_admin_billing_invoice_path(@invoice), alert: 'Could not send the invoice email.'
  end

  def mark_paid
    amount = params[:amount].present? ? params[:amount].to_d : @invoice.balance_due
    AiTools::Billing::PaymentRecorder.record!(
      account: @invoice.account, invoice: @invoice, amount: amount, actor: current_super_admin,
      method: params[:method].presence || 'manual', reference: params[:reference].presence,
      payment_type: 'manual', notes: params[:notes].presence
    )
    redirect_to super_admin_billing_invoice_path(@invoice), notice: "Payment recorded for #{@invoice.invoice_number}."
  rescue StandardError => e
    redirect_to super_admin_billing_invoice_path(@invoice), alert: e.message
  end

  def void
    @invoice.update!(status: 'void')
    redirect_to super_admin_billing_invoice_path(@invoice), notice: "Invoice #{@invoice.invoice_number} voided."
  end

  def renew
    renewal = AiTools::PackageRenewal.new(@account, actor: current_super_admin, renewal_date: params[:renewal_date].presence).perform
    package = AiTools::PackageCatalog.package_for(@account.id)
    price = package&.price.to_d || 0.to_d
    invoice = AiTools::Billing::InvoiceBuilder.create!(
      account: @account, actor: current_super_admin, package: package,
      cycle_id: renewal.cycle_id || AiTools::BillingCycle.current_id(@account.id),
      period_start: renewal.period_start, period_end: renewal.period_end,
      line_items: [{ description: "#{package&.name || 'AI package'} renewal", quantity: 1,
                     unit_price: price, amount: price }],
      paid: price.positive?, payment_type: 'package_renewal',
      payment_method: params[:payment_method].presence || 'manual',
      payment_reference: params[:payment_reference].presence,
      notes: "Package renewal (#{renewal.period_start&.to_date} → #{renewal.period_end && (renewal.period_end - 1.day).to_date})"
    )
    redirect_to super_admin_billing_invoice_path(invoice), notice: "Renewed #{@account.name} and generated #{invoice.invoice_number}."
  rescue AiTools::PackageRenewal::Error, AiTools::Billing::InvoiceBuilder::Error, ActiveRecord::RecordInvalid => e
    redirect_to super_admin_billing_path, alert: e.message
  end

  def topup
    result = AiTools::Billing::TopUp.call(
      account: @account, credits: params[:credits], amount: params[:amount].presence || 0,
      actor: current_super_admin, method: params[:method].presence || 'manual',
      reference: params[:reference].presence, notes: params[:notes].presence
    )
    redirect_to super_admin_billing_invoice_path(result[:invoice]), notice: "Added #{params[:credits]} credits to #{@account.name}."
  rescue AiTools::Billing::TopUp::Error, AiTools::Billing::InvoiceBuilder::Error, ArgumentError => e
    redirect_to super_admin_billing_path, alert: e.message
  end

  private

  def account_billing_row(account)
    quota = AiTools::AiQuota.status(account.id)
    cycle = AiTools::BillingCycle.current(account.id, create: false)
    {
      account: account, quota: quota, cycle: cycle,
      package: AiTools::PackageCatalog.package_for(account.id),
      package_label: AiTools::PackageCatalog.label_for(account.id),
      rag: AiTools::RagReindexQuota.status(account.id)
    }
  end

  def filtered_invoices
    scope = AiToolsAiInvoice.includes(:account, :cycle).latest_first
    scope = scope.where('invoice_number ILIKE ? OR account_name ILIKE ?', "%#{@filters[:q]}%", "%#{@filters[:q]}%") if @filters[:q].present?
    scope = scope.where(status: @filters[:status]) if AiToolsAiInvoice::STATUSES.include?(@filters[:status])
    scope = scope.where(account_id: @filters[:account_id]) if @filters[:account_id].positive?
    scope = scope.where(cycle_id: @filters[:cycle_id]) if @filters[:cycle_id].positive?
    scope.limit(100)
  end

  def filtered_payments
    scope = AiToolsAiPayment.includes(:account, :invoice).latest_first
    scope = scope.where(account_id: @filters[:account_id]) if @filters[:account_id].positive?
    scope = scope.where(cycle_id: @filters[:cycle_id]) if @filters[:cycle_id].positive?
    scope = scope.where(status: @filters[:status]) if AiToolsAiPayment::STATUSES.include?(@filters[:status])
    scope.limit(100)
  end

  def filtered_credit_history
    scope = AiToolsAiCreditTransaction.order(created_at: :desc, id: :desc)
    scope = scope.where(account_id: @filters[:account_id]) if @filters[:account_id].positive?
    scope.limit(100)
  end

  def set_invoice
    @invoice = AiToolsAiInvoice.includes(:account, :cycle).find(params[:id])
  end

  def set_account
    @account = Account.find(params[:account_id])
  end
end
