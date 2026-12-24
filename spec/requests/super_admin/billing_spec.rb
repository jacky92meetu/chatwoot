require 'rails_helper'

RSpec.describe 'Super Admin billing dashboard', type: :request do
  let(:account) { create(:account) }
  let(:super_admin) { create(:super_admin) }

  before do
    sign_in(super_admin, scope: :super_admin)
  end

  it 'renders the billing dashboard and an invoice print/email flow' do
    invoice = AiTools::Billing::InvoiceBuilder.create!(
      account: account, actor: super_admin, currency: 'USD',
      line_items: [{ description: 'Pro package renewal', quantity: 1, unit_price: 50, amount: 50 }],
      paid: true, payment_type: 'package_renewal'
    )

    AiToolsHubConfig.create!(
      account_id: account.id, config_type: 'setting', name: 'package_limit',
      default_value: { 'name' => 'package_limit', 'type' => 'setting',
                       'value' => { 'ai_quota_mode' => 'cycle', 'ai_replies_month' => 5000,
                                    'billing_timezone' => 'UTC', 'billing_period_start_on' => '2026-12-01',
                                    'billing_period_end_on' => '2027-01-31', 'billing_cycle_anchor_on' => '2027-02-01' } }
    )
    cycle = AiToolsAiUsagePeriod.find_or_initialize_by(account_id: account.id, period_start: Time.utc(2026, 12, 1))
    cycle.update!(period_end: Time.utc(2027, 1, 1), status: 'active')

    get '/super_admin/billing'
    expect(response).to have_http_status(:success)
    expect(response.body).to include(invoice.invoice_number)
    expect(response.body).to include('2026-12-01 → 2027-01-31')

    get "/super_admin/billing/invoices/#{invoice.id}"
    expect(response).to have_http_status(:success)

    get "/super_admin/billing/invoices/#{invoice.id}/print"
    expect(response).to have_http_status(:success)
    expect(response.body).to include('INVOICE')

    ActionMailer::Base.deliveries.clear
    post "/super_admin/billing/invoices/#{invoice.id}/email", params: { email: 'billing@example.com' }
    expect(response).to redirect_to(super_admin_billing_invoice_path(invoice))
    expect(ActionMailer::Base.deliveries.last.to).to eq(['billing@example.com'])
  end
end
