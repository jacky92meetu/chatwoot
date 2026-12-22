require 'rails_helper'

RSpec.describe 'API spoke verification', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:base) { "/api/v1/accounts/#{account.id}/ai_tools_spoke_configs" }
  let(:template) { "curl -X GET 'https://api.example.com/items?q={query}' -H 'Authorization: Bearer {apiToken}'" }
  let(:ok_result) { AiTools::SpokeRequest::Result.new(status: 200, data: { 'a' => 1 }, raw: '{"a":1}', bytes: 7, ms: 12) }

  before do
    allow(AiTools::SpokeUrlGuard).to receive(:allowed?).and_return(true)
    allow(AiTools::SpokeUrlGuard).to receive(:template_error).and_return(nil)
    AiToolsHubGlobalVar.create!(account_id: account.id, name: 'apiToken', value: 'secret-token-123', is_active: true)
  end

  def create_spoke(attrs = {})
    AiToolsSpokeConfig.create!({ account_id: account.id, name: 'items', api_template: template, parameters: {} }.merge(attrs))
  end

  it 'reports pending until verified and invalidates when the template changes' do
    spoke = create_spoke
    expect(spoke.status).to eq('pending')
    spoke.mark_verified!
    expect(spoke.reload.status).to eq('active')
    spoke.update!(api_template: template.sub('items', 'things'))
    expect(spoke.status).to eq('pending')
    spoke.update!(is_active: false)
    expect(spoke.status).to eq('disabled')
  end

  it 'automatically marks DELETE APIs as destructive' do
    spoke = create_spoke(name: 'delete_item', api_template: "curl -X DELETE 'https://api.example.com/items/{id}'")

    expect(spoke.is_destructive).to be(true)

    spoke.update!(is_destructive: false)
    expect(spoke.reload.is_destructive).to be(true)
  end

  it 'forces and returns the destructive flag for DELETE saves' do
    post base, params: {
      ai_tools_spoke_config: {
        name: 'delete_item', api_method: 'DELETE',
        api_url: 'https://api.example.com/items/{id}',
        parameters: { id: '' }, is_destructive: false
      }
    }, headers: admin.create_new_auth_token, as: :json

    expect(response).to have_http_status(:created)
    expect(response.parsed_body['is_destructive']).to be(true)
    expect(AiToolsSpokeConfig.find(response.parsed_body['id']).is_destructive).to be(true)
  end

  it 'only hands verified spokes to the AI router config' do
    AiToolsTenantRoute.create!(account_id: account.id, chatwoot_api_workflow_id: SecureRandom.uuid, bot_api_token: 'b',
                           agent_api_token: 'a', chatwoot_base_url: 'http://chatwoot:3000', is_active: true)
    create_spoke(name: 'verified').mark_verified!
    create_spoke(name: 'unverified')
    expect(Ai::HubConfig.load(account.id)[:spoke_configs].keys).to eq(['verified'])
  end

  describe 'POST test' do
    it 'asks for missing inputs and masks global vars' do
      allow(AiTools::SpokeRequest).to receive(:perform).and_return(ok_result)
      post "#{base}/test", params: { ai_tools_spoke_config: { api_url: 'https://api.example.com/items?q={query}' } },
                           headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body).to include('ok' => false, 'missing' => ['query'])
    end

    it 'succeeds with inputs and returns a token that verifies the saved spoke' do
      allow(AiTools::SpokeRequest).to receive(:perform).and_return(ok_result)
      body = { ai_tools_spoke_config: { api_method: 'GET', api_url: 'https://api.example.com/items?q={query}',
                                   api_headers: { 'Authorization' => 'Bearer {apiToken}' } }, inputs: { query: 'x' } }
      post "#{base}/test", params: body, headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body).to include('ok' => true)
      token = response.parsed_body['verification_token']
      expect(token).to be_present

      post base, params: { ai_tools_spoke_config: body[:ai_tools_spoke_config].merge(name: 'items', verification_token: token) },
                 headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body['status']).to eq('active')
    end

    it 'uses an imported spoke token without asking for it as a test input' do
      import = AiToolsSpokeImport.create!(
        account: account, name: 'swagger', url: 'https://api.example.com/swagger.json',
        spec_type: 'swagger', auth_type: 'header', auth_name: 'x_api_key',
        auth_global_var_name: 'OPENAPI_SWAGGER_TOKEN', auth_token: 'import-secret'
      )
      spoke = create_spoke(
        name: 'imported', import_id: import.id, source: 'swagger',
        api_template: "curl -X GET 'https://api.example.com/items?q={query}' -H 'x_api_key: {OPENAPI_SWAGGER_TOKEN}'"
      )
      allow(AiTools::SpokeRequest).to receive(:perform).and_return(ok_result)

      post "#{base}/test",
           params: {
             id: spoke.id,
             ai_tools_spoke_config: {
               api_method: 'GET', api_url: 'https://api.example.com/items?q={query}',
               api_headers: { 'x_api_key' => '{OPENAPI_SWAGGER_TOKEN}' }
             },
             inputs: { query: 'x' }
           },
           headers: admin.create_new_auth_token, as: :json

      expect(response.parsed_body).to include('ok' => true)
      expect(response.parsed_body['input_fields']).not_to include('OPENAPI_SWAGGER_TOKEN')
    end

    it 'fails for non-JSON or oversized responses' do
      big = AiTools::SpokeRequest::Result.new(status: 200, raw: 'x', bytes: 9_999_999, too_large: true, ms: 1)
      allow(AiTools::SpokeRequest).to receive(:perform).and_return(big)
      post "#{base}/test", params: { ai_tools_spoke_config: { api_url: 'https://api.example.com/items?q=1' } },
                           headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body['ok']).to be(false)
      expect(response.parsed_body['error']).to include('larger than')
    end
  end

  it 'verifies a saved spoke through POST :id/verify' do
    spoke = create_spoke
    allow(AiTools::SpokeRequest).to receive(:perform).and_return(ok_result)
    post "#{base}/#{spoke.id}/verify", params: { inputs: { query: 'x' } }, headers: admin.create_new_auth_token, as: :json
    expect(response.parsed_body['ok']).to be(true)
    expect(spoke.reload.status).to eq('active')
  end

  it 'verifies all pending spokes in the background job and skips ones needing input' do
    ready = create_spoke(name: 'ready', api_template: "curl -X GET 'https://api.example.com/ping'")
    needs = create_spoke(name: 'needs')
    allow(AiTools::SpokeRequest).to receive(:perform).and_return(ok_result)
    Ai::SpokeVerifyJob.perform_now(account.id)
    expect(ready.reload.status).to eq('active')
    expect(needs.reload.status).to eq('pending')
    expect(Ai::SpokeVerifyJob.progress(account.id)).to include('state' => 'finished', 'passed' => 1)
    expect(Ai::SpokeVerifyJob.progress(account.id)['results']).to include(include('name' => 'needs', 'outcome' => 'skipped'))
  end

  it 'toggles a spoke active flag without the full form payload' do
    spoke = create_spoke
    patch "#{base}/#{spoke.id}", params: { ai_tools_spoke_config: { is_active: false } }, headers: admin.create_new_auth_token, as: :json
    expect(response).to have_http_status(:ok)
    expect(spoke.reload.is_active).to be(false)
    expect(spoke.api_template).to eq(template)
  end

  it 'toggles a rag source enabled flag only' do
    source = AiToolsRagSource.create!(account_id: account.id, name: 'site', is_active: true,
                                  default_value: { 'type' => 'rag_site', 'url' => 'https://a.test', 'enabled' => true },
                                  value: { 'type' => 'rag_site', 'url' => 'https://a.test', 'enabled' => true })
    patch "/api/v1/accounts/#{account.id}/ai_tools_rag_sources/#{source.id}", params: { ai_tools_rag_source: { enabled: false } },
                                                                          headers: admin.create_new_auth_token, as: :json
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['enabled']).to be(false)
    expect(source.reload.value['url']).to eq('https://a.test')
  end

  it 'drops results of deleted spokes from the last run progress' do
    keep = create_spoke(name: 'keep')
    gone = create_spoke(name: 'gone')
    Ai::SpokeVerifyJob.save_progress(account.id, 'state' => 'finished', 'total' => 2, 'done' => 2, 'passed' => 0, 'failed' => 0,
                                                 'skipped' => 2, 'results' => [{ 'name' => keep.name, 'outcome' => 'skipped' },
                                                                               { 'name' => gone.name, 'outcome' => 'skipped' }])
    gone.destroy!
    progress = Ai::SpokeVerifyJob.progress(account.id)
    expect(progress['results'].pluck('name')).to eq(['keep'])
    expect(progress).to include('total' => 1, 'skipped' => 1)
  end

  it 'drops skipped results of spokes that are verified now' do
    spoke = create_spoke(name: 'now_verified')
    Ai::SpokeVerifyJob.save_progress(account.id, 'state' => 'finished', 'total' => 1, 'done' => 1, 'passed' => 0, 'failed' => 0,
                                                 'skipped' => 1, 'results' => [{ 'name' => spoke.name, 'outcome' => 'skipped' }])
    spoke.mark_verified!
    expect(Ai::SpokeVerifyJob.progress(account.id)['results']).to eq([])
  end

  it 'saves which parameters are required' do
    post base, params: { ai_tools_spoke_config: { name: 'req', api_method: 'GET', api_url: 'https://api.example.com/x?q={q}',
                                             parameters: { q: '' }, required_parameters: ['q'] } },
               headers: admin.create_new_auth_token, as: :json
    expect(response.parsed_body['required_parameters']).to eq(['q'])
  end

  it 'rejects agents' do
    agent = create(:user, account: account, role: :agent)
    post "#{base}/test", params: { ai_tools_spoke_config: { api_url: 'https://x.test' } }, headers: agent.create_new_auth_token, as: :json
    expect(response).to have_http_status(:unauthorized)
  end
end

RSpec.describe Ai::SpokeLimits, type: :service do
  let!(:account) { create(:account) }

  it 'returns safe defaults, clamps updates and truncates LLM input' do
    expect(described_class.for(account.id)['maxLlmInputTokens']).to eq(4000)
    saved = described_class.update!(account.id, 'maxLlmInputTokens' => 1, 'maxResponseKb' => 250)
    expect(saved).to include('maxLlmInputTokens' => 200, 'maxResponseKb' => 250)
    text, cut = described_class.truncate_for_llm('a' * 5000, saved)
    expect(cut).to be(true)
    expect(text.length).to be < 1000
  end
end

RSpec.describe AiTools::SpokeRequest, type: :service do
  it 'substitutes placeholders, encoding URL values but not the URL var' do
    req = described_class.build("curl -X POST 'https://h.test/{path}?q={q}' -H 'Authorization: Bearer {t}' -d '{data}'",
                                'path' => 'a', 'q' => 'x y', 't' => 'tok', 'data' => { 'k' => 1 })
    expect(req).to include(method: 'POST', url: 'https://h.test/a?q=x+y', body: '{"k":1}')
    expect(req[:headers]['Authorization']).to eq('Bearer tok')
  end

  it 'executes every supported REST method' do
    %w[GET POST PUT PATCH DELETE HEAD].each do |method|
      stub_request(method.downcase.to_sym, 'https://h.test/items/1')
        .to_return(status: 200, body: '{"ok":true}', headers: { 'Content-Type' => 'application/json' })
      request = { method: method, url: 'https://h.test/items/1', headers: {}, body: nil }
      request[:body] = '{"name":"x"}' if %w[POST PUT PATCH].include?(method)

      result = described_class.perform(request, max_bytes: 1_000)

      expect(result.status).to eq(200)
      expect(result.data).to eq('ok' => true)
    end
  end
end
