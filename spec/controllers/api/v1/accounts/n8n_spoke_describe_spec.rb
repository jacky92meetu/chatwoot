require 'rails_helper'

RSpec.describe 'API spoke describe', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:url) { "/api/v1/accounts/#{account.id}/n8n_spoke_configs/describe" }
  let(:body) { { n8n_spoke_config: { name: 'items', api_method: 'GET', api_url: 'https://api.example.com/items?q={query}' }, preview: '{"a":1}' } }
  let(:suggestions) do
    { 'ai_intent_instruction' => 'Use for order questions.',
      'ai_data_request_instruction' => 'q', 'ai_output_instruction' => 'o' }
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

  it 'needs a verified response' do
    post_describe(body.merge(preview: ''))
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it 'is refused when switched off' do
    Ai::SpokeDescribeFeature.update!(account.id, enabled: false)
    post_describe
    expect(response).to have_http_status(:forbidden)
  end

  it 'is refused at the daily limit' do
    Ai::SpokeDescribeFeature.update!(account.id, max_per_day: 1)
    N8nAiLlmUsage.create!(account_id: account.id, role: 'gap', source: 'spoke_describe', cost_usd: 0.001, created_at: Time.current)
    post_describe
    expect(response).to have_http_status(:too_many_requests)
  end
end
