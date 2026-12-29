require 'rails_helper'

RSpec.describe 'Super Admin AI package publish', type: :request do
  let(:super_admin) { create(:super_admin) }

  before { sign_in(super_admin, scope: :super_admin) }

  describe 'POST /super_admin/ai_package_catalog/publish' do
    it 'triggers the Netlify build hook' do
      stub = stub_request(:post, 'https://api.netlify.com/build_hooks/abc').to_return(status: 200)

      with_modified_env(NETLIFY_BUILD_HOOK_URL: 'https://api.netlify.com/build_hooks/abc') { post '/super_admin/ai_package_catalog/publish' }

      expect(stub).to have_been_requested
      expect(flash[:notice]).to include('Website rebuild triggered')
    end

    it 'alerts when no hook is configured' do
      with_modified_env(NETLIFY_BUILD_HOOK_URL: '') { post '/super_admin/ai_package_catalog/publish' }

      expect(flash[:alert]).to include('NETLIFY_BUILD_HOOK_URL')
    end

    it 'alerts when the hook fails' do
      stub_request(:post, 'https://api.netlify.com/build_hooks/abc').to_return(status: 500)

      with_modified_env(NETLIFY_BUILD_HOOK_URL: 'https://api.netlify.com/build_hooks/abc') { post '/super_admin/ai_package_catalog/publish' }

      expect(flash[:alert]).to include('failed')
    end
  end
end
