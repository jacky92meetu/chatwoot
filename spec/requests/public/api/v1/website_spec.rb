require 'rails_helper'

RSpec.describe 'Public website API' do
  describe 'GET /public/api/v1/ai_packages' do
    before { AiToolsAiPackage.ensure_defaults! }

    it 'lists packages with price and limits only' do
      get '/public/api/v1/ai_packages'

      expect(response).to have_http_status(:ok)
      pkg = response.parsed_body['payload'].find { |p| p['slug'] == 'growth' }
      expect(pkg.keys).to contain_exactly('name', 'slug', 'price', 'currency', 'limits')
      expect(pkg['limits']).to include('spokes' => 50, 'ai_replies_month' => 2000)
      expect(pkg['currency']).to eq('USD')
      expect(pkg['price']).to eq(19.0)
    end
  end

  describe 'POST /public/api/v1/signups' do
    let(:params) { { email: 'new@example.com', password: 'Password1!', account_name: 'Acme', user_full_name: 'Jane Doe' } }

    before { allow(GlobalConfigService).to receive(:account_signup_enabled?).and_return(true) }

    it 'creates the account and user without exposing tokens' do
      expect { post '/public/api/v1/signups', params: params }.to change(Account, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(response.body).not_to include('access_token')
      expect(User.find_by(email: 'new@example.com').name).to eq('Jane Doe')
      expect(Account.last.name).to eq('Acme')
    end

    it 'returns 422 when the user already exists' do
      create(:user, email: 'new@example.com')
      post '/public/api/v1/signups', params: params

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'returns 404 when signup is disabled' do
      allow(GlobalConfigService).to receive(:account_signup_enabled?).and_return(false)
      post '/public/api/v1/signups', params: params

      expect(response).to have_http_status(:not_found)
    end
  end
end
