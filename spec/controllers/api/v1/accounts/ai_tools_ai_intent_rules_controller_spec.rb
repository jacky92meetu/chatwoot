require 'rails_helper'

RSpec.describe 'AI intent rules and privacy APIs', type: :request do
  let!(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:rules_url) { "/api/v1/accounts/#{account.id}/ai_tools_ai_intent_rules" }
  let(:privacy_url) { "/api/v1/accounts/#{account.id}/ai_tools_ai_privacy" }

  describe 'intent rules' do
    before { AiToolsAiIntentRule.where(account_id: account.id).delete_all }

    it 'creates, lists, updates and deletes rules for administrators' do
      post rules_url, params: { ai_tools_ai_intent_rule: { name: 'pricing', description: 'Prices', keywords: %w[Price cost] } },
                      headers: admin.create_new_auth_token, as: :json
      expect(response).to have_http_status(:created)
      id = response.parsed_body['id']
      expect(response.parsed_body['keywords']).to eq(%w[price cost])

      patch "#{rules_url}/#{id}", params: { ai_tools_ai_intent_rule: { keywords: ['fee'], is_active: false } },
                                  headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body).to include('keywords' => ['fee'], 'is_active' => false)

      get rules_url, headers: admin.create_new_auth_token
      expect(response.parsed_body.pluck('name')).to eq(['pricing'])

      delete "#{rules_url}/#{id}", headers: admin.create_new_auth_token
      expect(response).to have_http_status(:no_content)
    end

    it 'blocks creating a new rule when the keyword rule limit is reached' do
      Ai::PackageLimitSettings.update!(account.id, 'keyword_rules' => 1)
      AiToolsAiIntentRule.create!(account: account, name: 'existing_rule', keywords: ['existing'])

      post rules_url, params: { ai_tools_ai_intent_rule: { name: 'another_rule', keywords: ['another'] } },
                      headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to match(/AI keyword rules limit reached \(1\)/)
    end

    it 'bulk deactivates selected rules' do
      first = AiToolsAiIntentRule.create!(account: account, name: 'bulk_one', keywords: ['one'])
      second = AiToolsAiIntentRule.create!(account: account, name: 'bulk_two', keywords: ['two'])

      post "#{rules_url}/bulk", params: { bulk_action: 'deactivate', ids: [first.id] },
                              headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      expect(first.reload.is_active).to be(false)
      expect(second.reload.is_active).to be(true)
    end

    it 'does not expose another account rules' do
      other = create(:account)
      AiToolsAiIntentRule.where(account_id: other.id).delete_all
      AiToolsAiIntentRule.create!(account: other, name: 'secret', keywords: ['x'])

      get rules_url, headers: admin.create_new_auth_token

      expect(response.parsed_body).to be_empty
    end

    it 'blocks agents' do
      get rules_url, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'PII Guard setting' do
    it 'is off by default and exposes both the superadmin feature gate and account switch' do
      get privacy_url, headers: admin.create_new_auth_token
      expect(response.parsed_body).to include('pii_guard_enabled' => false, 'pii_guard_feature_enabled' => false,
                                             'pii_guard_active' => false)
    end

    it 'lets an administrator toggle the account switch only when the feature gate is enabled' do
      patch privacy_url, params: { pii_guard_enabled: true }, headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body['pii_guard_enabled']).to be(true)
      expect(response.parsed_body['pii_guard_feature_enabled']).to be(false)
      expect(response.parsed_body['pii_guard_active']).to be(false)
      expect(Ai::PiiSettings.enabled?(account.id)).to be(false)

      Ai::PiiSettings.update_feature!(account.id, enabled: true)
      expect(Ai::PiiSettings.enabled?(account.id)).to be(true)

      patch privacy_url, params: { pii_guard_enabled: false }, headers: admin.create_new_auth_token, as: :json
      expect(response.parsed_body['pii_guard_enabled']).to be(false)
      expect(response.parsed_body['pii_guard_feature_enabled']).to be(true)
      expect(Ai::PiiSettings.enabled?(account.id)).to be(false)
    end

    it 'blocks agents' do
      patch privacy_url, params: { pii_guard_enabled: true }, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end
end
