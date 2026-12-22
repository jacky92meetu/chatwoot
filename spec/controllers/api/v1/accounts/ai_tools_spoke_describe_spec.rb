require 'rails_helper'

RSpec.describe 'API spoke describe', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:url) { "/api/v1/accounts/#{account.id}/ai_tools_spoke_configs/describe" }
  let(:body) { { ai_tools_spoke_config: { name: 'items', api_method: 'GET', api_url: 'https://api.example.com/items?q={query}' }, preview: '{"a":1}' } }
  let(:suggestions) do
    { 'ai_intent_instruction' => 'Use for order questions.',
      'ai_data_request_instruction' => 'q', 'ai_output_instruction' => 'o' }
  end

  before do
    allow(AiTools::SpokeUrlGuard).to receive(:allowed?).and_return(true)
    allow(AiTools::SpokeUrlGuard).to receive(:template_error).and_return(nil)
  end

  def post_describe(params = body)
    post url, params: params, headers: admin.create_new_auth_token, as: :json
  end

  it 'drafts all fields from the verified response' do
    allow_any_instance_of(Ai::SpokeDescriber).to receive(:call).and_return(suggestions) # rubocop:disable RSpec/AnyInstance
    post_describe
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['suggestions']).to eq(suggestions)
  end

  it 'generates the AI intent instruction instead of the description' do
    expect(Ai::SpokeDescriber::FIELDS.keys).to include('ai_intent_instruction')
    expect(Ai::SpokeDescriber::FIELDS.keys).not_to include('description')
  end

  it 'drafts from the API details when there is no verified response' do
    describer = instance_double(Ai::SpokeDescriber, call: suggestions)
    allow(Ai::SpokeDescriber).to receive(:new).and_return(describer)
    post_describe(body.merge(preview: ''))
    expect(response).to have_http_status(:ok)
    expect(Ai::SpokeDescriber).to have_received(:new).with(hash_including(preview: ''))
  end

  it 'puts the body and description in the prompt without a response' do
    describer = Ai::SpokeDescriber.new(
      account_id: 1, placeholders: %w[name],
      tool: { name: 'items', method: 'POST', url: 'https://x/items', description: 'Create item',
              body: '{"name":"{name}"}', required: %w[name] }
    )
    prompt = describer.send(:user_prompt)
    expect(prompt).to include('Create item', '{"name":"{name}"}', 'Required values: name', 'no sample API response')
  end

  it 'passes a saved imported spoke auth placeholder separately from customer inputs' do
    import = AiToolsSpokeImport.create!(
      account: account, name: 'orders', url: 'https://api.example.com/openapi.json', spec_type: 'openapi',
      auth_type: 'header', auth_name: 'x_api_key', auth_global_var_name: 'OPENAPI_ORDER_TOKEN', auth_token: 'secret'
    )
    spoke = AiToolsSpokeConfig.create!(
      account: account, name: 'order_lookup', import_id: import.id, source: 'openapi',
      api_template: "curl -X GET 'https://api.example.com/orders/{order_id}' -H 'x_api_key: {OPENAPI_ORDER_TOKEN}'"
    )
    describer = instance_double(Ai::SpokeDescriber, call: suggestions)
    allow(Ai::SpokeDescriber).to receive(:new).and_return(describer)

    post url, params: {
      id: spoke.id,
      ai_tools_spoke_config: {
        name: 'order_lookup', api_method: 'GET', api_url: 'https://api.example.com/orders/{order_id}',
        api_headers: { 'x_api_key' => '{OPENAPI_ORDER_TOKEN}' }
      },
      preview: ''
    }, headers: admin.create_new_auth_token, as: :json

    expect(Ai::SpokeDescriber).to have_received(:new).with(
      hash_including(tool: hash_including(auth_placeholders: ['OPENAPI_ORDER_TOKEN'], parameters: {}))
    )
  end

  it 'is refused when switched off' do
    Ai::SpokeDescribeFeature.update!(account.id, enabled: false)
    post_describe
    expect(response).to have_http_status(:forbidden)
  end

  it 'is refused at the daily limit' do
    Ai::SpokeDescribeFeature.update!(account.id, max_per_day: 1)
    AiToolsAiLlmUsage.create!(account_id: account.id, role: 'gap', source: 'spoke_describe', cost_usd: 0.001, created_at: Time.current)
    post_describe
    expect(response).to have_http_status(:too_many_requests)
  end
end
