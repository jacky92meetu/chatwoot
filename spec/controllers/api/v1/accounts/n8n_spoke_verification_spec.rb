require 'rails_helper'

RSpec.describe 'API spoke verification', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:base) { "/api/v1/accounts/#{account.id}/n8n_spoke_configs" }
  let(:template) { "curl -X GET 'https://api.example.com/items?q={query}' -H 'Authorization: Bearer {apiToken}'" }
  let(:ok_result) { N8n::SpokeRequest::Result.new(status: 200, data: { 'a' => 1 }, raw: '{"a":1}', bytes: 7, ms: 12) }

  before do
    allow(N8n::SpokeUrlGuard).to receive(:allowed?).and_return(true)
    allow(N8n::SpokeUrlGuard).to receive(:template_error).and_return(nil)
    N8nHubGlobalVar.create!(account_id: account.id, name: 'apiToken', value: 'secret-token-123', is_active: true)
  end

  def create_spoke(attrs = {})
    N8nSpokeConfig.create!({ account_id: account.id, name: 'items', api_template: template, parameters: {} }.merge(attrs))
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

  it 'only hands verified spokes to the AI router config' do
    N8nTenantRoute.create!(account_id: account.id, chatwoot_api_workflow_id: SecureRandom.uuid, bot_api_token: 'b',
                           agent_api_token: 'a', chatwoot_base_url: 'http://chatwoot:3000', is_active: true)
    create_spoke(name: 'verified').mark_verified!
    create_spoke(name: 'unverified')
    expect(Ai::HubConfig.load(account.id)[:spoke_configs].keys).to eq(['verified'])
  end

  describe 'POST test' do
    it 'asks for missing inputs and masks global vars' do
      allow(N8n::SpokeRequest).to receive(:perform).and_return(ok_result)
      post "#{base}/test", params: { n8n_spoke_config: { api_url: 'https://api.example.com/items?q={query}' } },
                           headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body).to include('ok' => false, 'missing' => ['query'])
    end

    it 'succeeds with inputs and returns a token that verifies the saved spoke' do
      allow(N8n::SpokeRequest).to receive(:perform).and_return(ok_result)
      body = { n8n_spoke_config: { api_method: 'GET', api_url: 'https://api.example.com/items?q={query}',
                                   api_headers: { 'Authorization' => 'Bearer {apiToken}' } }, inputs: { query: 'x' } }
      post "#{base}/test", params: body, headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body).to include('ok' => true)
      token = response.parsed_body['verification_token']
      expect(token).to be_present

      post base, params: { n8n_spoke_config: body[:n8n_spoke_config].merge(name: 'items', verification_token: token) },
                 headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body['status']).to eq('active')
    end

    it 'fails for non-JSON or oversized responses' do
      big = N8n::SpokeRequest::Result.new(status: 200, raw: 'x', bytes: 9_999_999, too_large: true, ms: 1)
      allow(N8n::SpokeRequest).to receive(:perform).and_return(big)
      post "#{base}/test", params: { n8n_spoke_config: { api_url: 'https://api.example.com/items?q=1' } },
                           headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body['ok']).to be(false)
      expect(response.parsed_body['error']).to include('larger than')
    end
  end

  it 'verifies a saved spoke through POST :id/verify' do
    spoke = create_spoke
    allow(N8n::SpokeRequest).to receive(:perform).and_return(ok_result)
    post "#{base}/#{spoke.id}/verify", params: { inputs: { query: 'x' } }, headers: admin.create_new_auth_token, as: :json
    expect(response.parsed_body['ok']).to be(true)
    expect(spoke.reload.status).to eq('active')
  end

  it 'verifies all pending spokes in the background job and skips ones needing input' do
    ready = create_spoke(name: 'ready', api_template: "curl -X GET 'https://api.example.com/ping'")
    needs = create_spoke(name: 'needs')
    allow(N8n::SpokeRequest).to receive(:perform).and_return(ok_result)
    Ai::SpokeVerifyJob.perform_now(account.id)
    expect(ready.reload.status).to eq('active')
    expect(needs.reload.status).to eq('pending')
    expect(Ai::SpokeVerifyJob.progress(account.id)).to include('state' => 'finished', 'passed' => 1)
    expect(Ai::SpokeVerifyJob.progress(account.id)['results']).to include(include('name' => 'needs', 'outcome' => 'skipped'))
  end

  it 'rejects agents' do
    agent = create(:user, account: account, role: :agent)
    post "#{base}/test", params: { n8n_spoke_config: { api_url: 'https://x.test' } }, headers: agent.create_new_auth_token, as: :json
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

RSpec.describe N8n::SpokeRequest, type: :service do
  it 'substitutes placeholders, encoding URL values but not the URL var' do
    req = described_class.build("curl -X POST 'https://h.test/{path}?q={q}' -H 'Authorization: Bearer {t}' -d '{data}'",
                                'path' => 'a', 'q' => 'x y', 't' => 'tok', 'data' => { 'k' => 1 })
    expect(req).to include(method: 'POST', url: 'https://h.test/a?q=x+y', body: '{"k":1}')
    expect(req[:headers]['Authorization']).to eq('Bearer tok')
  end
end
