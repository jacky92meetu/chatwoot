require 'rails_helper'

RSpec.describe 'Super Admin AI packages', type: :request do
  let!(:super_admin) { create(:super_admin) }
  let!(:account) { create(:account) }
  let(:tenant) do
    N8nTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
  end

  before do
    tenant
    allow(Whatsapp::EvolutionClient).to receive(:configured?).and_return(false)
    N8nHubConfig.create!(
      account_id: account.id,
      config_type: 'setting',
      name: 'package_limit',
      default_value: {
        'name' => 'package_limit',
        'type' => 'setting',
        'value' => { 'ai_quota_mode' => 'cycle', 'ai_replies_month' => 10,
                     'rag_reindex_tokens_per_credit' => 100_000 }
      }
    )
  end

  it 'redirects unauthenticated visitors' do
    get '/super_admin/ai_packages'

    expect(response).to have_http_status(:redirect)
  end

  it 'renders package monitoring for authenticated super admins' do
    sign_in(super_admin, scope: :super_admin)

    get '/super_admin/ai_packages'

    expect(response).to have_http_status(:success)
    expect(response.body).to include('AI Packages', account.name, 'Renew now')
  end

  it 'returns the package monitor as JSON' do
    sign_in(super_admin, scope: :super_admin)

    get '/super_admin/ai_packages.json'

    expect(response).to have_http_status(:success)
    payload = response.parsed_body
    expect(payload['summary']['accounts']).to be >= 1
    expect(payload['accounts'].first).to include('account_name' => account.name, 'mode' => 'cycle')
  end

  it 'filters the account table by mode' do
    sign_in(super_admin, scope: :super_admin)

    get '/super_admin/ai_packages', params: { mode: 'credit' }

    expect(response).to have_http_status(:success)
    expect(response.body).to include('No accounts found.')
  end

  it 'renews an account through the super admin page' do
    sign_in(super_admin, scope: :super_admin)

    expect do
      post "/super_admin/ai_packages/#{account.id}/renew"
    end.to change(N8nAiPackageRenewal, :count).by(1)

    expect(response).to redirect_to(super_admin_ai_packages_path)
    expect(flash[:notice]).to include('usage reset')
  end

  it 'sets credits exactly through the super admin page' do
    sign_in(super_admin, scope: :super_admin)

    expect do
      post "/super_admin/ai_packages/#{account.id}/set_credits", params: { target_balance: -5 }
    end.to change(N8nAiCreditTransaction, :count).by(1)

    expect(response).to redirect_to(super_admin_ai_packages_path)
    expect(N8nAiCreditAccount.find_by(account_id: account.id).balance).to eq(-5)
    expect(N8nAiCreditTransaction.last).to have_attributes(reason: 'manual_set', target_balance: -5,
                                                           balance_after: -5)
  end

  it 'removes orphan Evolution instances through the super admin page' do
    cleanup = instance_double(Whatsapp::OrphanInstanceCleanup, preview: [{ name: 'orphan' }], purge!: ['orphan'])
    allow(Whatsapp::OrphanInstanceCleanup).to receive(:new).and_return(cleanup)
    sign_in(super_admin, scope: :super_admin)

    post '/super_admin/ai_packages/cleanup_whatsapp_instances'

    expect(response).to redirect_to(super_admin_ai_packages_path)
    expect(flash[:notice]).to include('Removed 1 orphan')
  end
end
