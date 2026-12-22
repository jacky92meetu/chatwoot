require 'rails_helper'

RSpec.describe 'ai_tools spoke imports', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:headers) { admin.create_new_auth_token }
  let(:base) { "/api/v1/accounts/#{account.id}/ai_tools_spoke_imports" }

  before do
    allow(AiTools::SpokeUrlGuard).to receive(:allowed?).and_return(true)
    allow(AiTools::SpokeUrlGuard).to receive(:template_error).and_return(nil)
  end

  it 'creates an import with an isolated token' do
    post base,
         params: {
           ai_tools_spoke_import: {
             name: 'test-api', url: 'https://api.test/openapi.json', spec_type: 'openapi',
             auth_type: 'header', auth_name: 'Authorization', auth_prefix: 'Bearer',
             auth_token: 'secret-token'
           }
         },
         headers: headers, as: :json

    expect(response).to have_http_status(:created)
    import = AiToolsSpokeImport.find(response.parsed_body['id'])
    expect(import).to have_attributes(
      auth_type: 'header', auth_name: 'Authorization', auth_prefix: 'Bearer',
      auth_global_var_name: 'OPENAPI_TEST_API_TOKEN'
    )
    expect(import.status).to eq('pending')
    expect(import.token_configured?).to be(true)
    expect(response.parsed_body).to include('status' => 'pending', 'token_configured' => true)
    expect(response.parsed_body).not_to include('auth_token' => 'secret-token')
    expect(import.auth_token).to eq('secret-token')
    expect(AiToolsHubGlobalVar.where(account_id: account.id).count).to eq(0)
  end

  it 'keeps the current token when an edit leaves the token blank and leaves imported APIs verified' do
    import = AiToolsSpokeImport.create!(
      account: account, name: 'test-api', url: 'https://api.test/openapi.json', spec_type: 'openapi',
      auth_type: 'header', auth_name: 'X_API_KEY', auth_global_var_name: 'TEST_API_TOKEN',
      auth_token: 'kept-token', last_synced_at: Time.current
    )
    spoke = AiToolsSpokeConfig.create!(
      account: account, name: 'lookup', import_id: import.id, source: 'openapi',
      api_template: 'curl -X GET https://api.test/items'
    )
    spoke.mark_verified!

    patch "#{base}/#{import.id}",
          params: { ai_tools_spoke_import: { url: 'https://api.test/changed.json' } },
          headers: headers, as: :json

    expect(response).to have_http_status(:ok)
    expect(import.reload).to have_attributes(status: 'pending', last_synced_at: nil, last_error: nil)
    expect(import.token_configured?).to be(true)
    expect(import.auth_token).to eq('kept-token')
    expect(spoke.reload).to be_verified
  end

  it 'replaces the secret when a new token is provided' do
    import = AiToolsSpokeImport.create!(
      account: account, name: 'test-api', url: 'https://api.test/openapi.json', spec_type: 'openapi',
      auth_type: 'header', auth_name: 'X_API_KEY', auth_global_var_name: 'TEST_API_TOKEN',
      auth_token: 'old-token'
    )

    patch "#{base}/#{import.id}",
          params: { ai_tools_spoke_import: { auth_token: 'new-token' } },
          headers: headers, as: :json

    expect(response).to have_http_status(:ok)
    expect(import.reload.auth_token).to eq('new-token')
    expect(response.parsed_body).not_to include('auth_token')
  end

  it 'rejects auth configuration without a token' do
    post base,
         params: {
           ai_tools_spoke_import: {
             name: 'test-api', url: 'https://api.test/openapi.json', spec_type: 'openapi',
             auth_type: 'header', auth_name: 'X_API_KEY'
           }
         },
         headers: headers, as: :json

    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body['error']).to include('token is required')
  end

  it 'is active after a successful sync regardless of API verification' do
    import = AiToolsSpokeImport.create!(
      account: account, name: 'status-api', url: 'https://api.test/openapi.json', spec_type: 'openapi'
    )
    expect(import.status).to eq('pending')

    import.update!(last_synced_at: Time.current)
    expect(import.status).to eq('active')

    import.update!(last_error: 'boom')
    expect(import.status).to eq('pending')

    import.update!(last_error: nil, is_active: false)
    expect(import.status).to eq('disabled')
  end

  it 'rejects changes while a Generate with AI run is active' do
    import = AiToolsSpokeImport.create!(account: account, name: 'locked', url: 'https://api.test/o.json')
    Ai::SpokeDescribeJob.save_progress(account.id, { 'state' => 'running', 'import_id' => import.id,
                                                     'started_at' => Time.current.iso8601, 'total' => 1, 'done' => 0 })

    patch "#{base}/#{import.id}", params: { ai_tools_spoke_import: { name: 'renamed' } }, headers: headers, as: :json
    expect(response).to have_http_status(:locked)

    get "#{base}/describe_progress", headers: headers, as: :json
    expect(response.parsed_body).to include('locked' => true, 'state' => 'running')
  end
end
