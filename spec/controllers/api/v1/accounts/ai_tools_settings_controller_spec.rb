require 'rails_helper'

RSpec.describe 'ai_tools settings APIs', type: :request do
  let!(:account) { create(:account) }
  let!(:other_account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:admin_headers) { admin.create_new_auth_token }
  let(:super_admin) do
    create(:super_admin).tap { |user| create(:account_user, account: account, user: user, role: :administrator) }
  end
  let(:super_admin_headers) { super_admin.create_new_auth_token }

  describe 'authorization and tenant isolation' do
    let!(:hub_config) do
      AiToolsHubConfig.create!(
        account: other_account,
        config_type: 'setting',
        name: 'other_account_setting',
        default_value: { 'name' => 'other_account_setting', 'value' => true }
      )
    end

    it 'rejects unauthenticated requests' do
      get "/api/v1/accounts/#{account.id}/ai_tools_hub_configs"

      expect(response).to have_http_status(:unauthorized)
    end

    it 'rejects non-administrators' do
      get "/api/v1/accounts/#{account.id}/ai_tools_hub_configs", headers: agent.create_new_auth_token

      expect(response).to have_http_status(:unauthorized)
    end

    it 'rejects account administrators who are not super admins for hub configs' do
      get "/api/v1/accounts/#{account.id}/ai_tools_hub_configs", headers: admin_headers

      expect(response).to have_http_status(:unauthorized)
    end

    it 'does not expose records belonging to another account' do
      get "/api/v1/accounts/#{account.id}/ai_tools_hub_configs/#{hub_config.id}", headers: super_admin_headers

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'hub configs' do
    let(:payload) do
      {
        ai_tools_hub_config: {
          config_type: 'setting',
          name: 'new_setting',
          value: nil,
          default_value: { name: 'new_setting', type: 'setting', value: true },
          description: 'A setting managed in Chatwoot',
          is_active: true
        }
      }
    end

    it 'creates, updates, lists, and deletes account-scoped records' do
      expect do
        post "/api/v1/accounts/#{account.id}/ai_tools_hub_configs", params: payload, headers: super_admin_headers, as: :json
      end.to change { AiToolsHubConfig.where(account_id: account.id).count }.by(1)

      expect(response).to have_http_status(:created)
      record_id = response.parsed_body['id']

      patch "/api/v1/accounts/#{account.id}/ai_tools_hub_configs/#{record_id}",
            params: { ai_tools_hub_config: { description: 'Updated' } },
            headers: super_admin_headers,
            as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['description']).to eq('Updated')

      get "/api/v1/accounts/#{account.id}/ai_tools_hub_configs", headers: super_admin_headers
      expect(response.parsed_body.pluck('id')).to include(record_id)

      expect do
        delete "/api/v1/accounts/#{account.id}/ai_tools_hub_configs/#{record_id}", headers: super_admin_headers
      end.to change(AiToolsHubConfig, :count).by(-1)
      expect(response).to have_http_status(:no_content)
    end
  end

  describe 'hub global variables' do
    let(:payload) do
      {
        ai_tools_hub_global_var: {
          name: 'API_URL',
          value: 'https://example.com',
          description: 'Shared API URL',
          is_secret: false,
          is_active: true
        }
      }
    end

    it 'creates an account-scoped JSON value' do
      post "/api/v1/accounts/#{account.id}/ai_tools_hub_global_vars",
           params: payload,
           headers: admin_headers,
           as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to include('name' => 'API_URL', 'value' => 'https://example.com')
      expect(AiToolsHubGlobalVar.find(response.parsed_body['id']).account_id).to eq(account.id)
    end
  end

  describe 'bulk actions' do
    it 'toggles selected global variables' do
      first = AiToolsHubGlobalVar.create!(account: account, name: 'BULK_ONE', value: 'one', is_active: true)
      second = AiToolsHubGlobalVar.create!(account: account, name: 'BULK_TWO', value: 'two', is_active: true)

      post "/api/v1/accounts/#{account.id}/ai_tools_hub_global_vars/bulk", params: { bulk_action: 'deactivate', ids: [first.id] },
           headers: admin_headers, as: :json

      expect(response).to have_http_status(:ok)
      expect(first.reload.is_active).to be(false)
      expect(second.reload.is_active).to be(true)
    end
  end

  describe 'rag sources' do
    let!(:source) do
      AiToolsRagSource.create!(
        account: account,
        name: 'main_site',
        default_value: { 'type' => 'rag_site', 'url' => 'https://example.com', 'enabled' => true },
        is_active: true
      )
    end

    it 'reports the page count from the latest successful run' do
      AiToolsRagRun.create!(
        account: account,
        status: 'success',
        started_at: 1.hour.ago,
        finished_at: 1.hour.ago,
        pages: 7,
        chunks: 21,
        per_site: { 'https://example.com' => { 'pages' => 7, 'chunks' => 21 } }
      )

      get "/api/v1/accounts/#{account.id}/ai_tools_rag_sources", headers: admin_headers

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to contain_exactly(
        include('id' => source.id, 'name' => 'main_site', 'pages' => 7)
      )
      expect(response.parsed_body.first).not_to have_key('chunks')
    end

    it 'exposes and updates the text of a small markdown file source' do
      config = { 'type' => 'rag_site', 'source_type' => 'file', 'enabled' => true, 'source_key' => 'file://x' }
      file_source = AiToolsRagSource.create!(account: account, name: 'Approved FAQ', default_value: config, value: config, is_active: true)
      file_source.create_rag_file!(account_id: account.id, filename: 'faq.md', content_type: 'text/markdown', content: '## Q\nA', byte_size: 6)
      allow(Ai::RagFileIndexJob).to receive(:perform_later)

      get "/api/v1/accounts/#{account.id}/ai_tools_rag_sources", headers: admin_headers
      row = response.parsed_body.find { |r| r['id'] == file_source.id }
      expect(row).to include('content' => '## Q\nA', 'editable_text' => true)

      patch "/api/v1/accounts/#{account.id}/ai_tools_rag_sources/#{file_source.id}", headers: admin_headers,
                                                                                params: { ai_tools_rag_source: { name: 'Approved FAQ', source_type: 'file', content: '## Q\nB' } }

      expect(response).to have_http_status(:ok)
      expect(file_source.reload.rag_file).to have_attributes(content: '## Q\nB', filename: 'faq.md')
      expect(Ai::RagFileIndexJob).to have_received(:perform_later).once
    end

    it 'reports zero pages before any successful run' do
      get "/api/v1/accounts/#{account.id}/ai_tools_rag_sources", headers: admin_headers

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to contain_exactly(
        include('id' => source.id, 'name' => 'main_site', 'pages' => 0)
      )
    end
  end

  describe 'spoke configs' do
    before { allow(AiTools::SpokeUrlGuard).to receive(:template_error).and_return(nil) }

    let(:payload) do
      {
        ai_tools_spoke_config: {
          name: 'order_status',
          description: 'Retrieve an order',
          parameters: { order_id: { required: true } },
          ai_intent_instruction: 'Use for order status questions.',
          api_method: 'GET',
          api_url: 'https://api.example.com/orders/{order_id}',
          response_template: { status: '{{response.status}}' },
          output_template: 'Status: {{status}}',
          ai_data_request_instruction: 'Collect the order ID.',
          ai_output_instruction: 'Answer concisely.',
          is_active: true
        }
      }
    end

    it 'creates an account-scoped spoke' do
      post "/api/v1/accounts/#{account.id}/ai_tools_spoke_configs",
           params: payload,
           headers: admin_headers,
           as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to include(
        'name' => 'order_status',
        'ai_intent_instruction' => 'Use for order status questions.'
      )
      expect(AiToolsSpokeConfig.find(response.parsed_body['id']).account_id).to eq(account.id)
    end
  end
end
