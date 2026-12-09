require 'rails_helper'

RSpec.describe Ai::HubConfig do
  let(:account) { create(:account) }

  before do
    N8nTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
  end

  def create_ai_bot_setting(attributes = {})
    N8nHubConfig.create!(
      account_id: account.id,
      config_type: 'setting',
      name: 'aiBotEnabled',
      default_value: { 'name' => 'aiBotEnabled', 'type' => 'setting', 'value' => true }.merge(attributes)
    )
  end

  describe '.load' do
    it 'exposes showName from the aiBotEnabled setting' do
      create_ai_bot_setting('showName' => 'Melorita')

      expect(described_class.load(account.id)[:ai_show_name]).to eq('Melorita')
    end

    it 'defaults showName to an empty string when the attribute is missing' do
      create_ai_bot_setting

      expect(described_class.load(account.id)[:ai_show_name]).to eq('')
    end

    it 'reads showName from the value override when present' do
      setting = create_ai_bot_setting
      setting.update!(value: { 'name' => 'aiBotEnabled', 'type' => 'setting', 'value' => true, 'showName' => 'Acme' })

      expect(described_class.load(account.id)[:ai_show_name]).to eq('Acme')
    end

    it 'excludes verified imported spokes when their import URL is disabled' do
      allow(N8n::SpokeUrlGuard).to receive(:allowed?).and_return(true)
      allow(N8n::SpokeUrlGuard).to receive(:template_error).and_return(nil)
      import = N8nSpokeImport.create!(
        account: account, name: 'disabled-api', url: 'https://api.test/openapi.json',
        spec_type: 'openapi', is_active: false
      )
      spoke = N8nSpokeConfig.create!(
        account: account, name: 'imported_order', import_id: import.id, source: 'openapi',
        api_template: 'curl -X GET https://api.test/orders'
      )
      spoke.mark_verified!

      expect(described_class.load(account.id)[:spoke_configs]).not_to have_key('imported_order')
    end
  end

  describe '.reply_with_show_name' do
    it 'prefixes the name followed by a newline' do
      expect(described_class.reply_with_show_name('Hello there', { ai_show_name: 'Melorita' }))
        .to eq("Melorita\nHello there")
    end

    it 'leaves the reply untouched when showName is blank' do
      expect(described_class.reply_with_show_name('Hello there', { ai_show_name: '' })).to eq('Hello there')
      expect(described_class.reply_with_show_name('Hello there', {})).to eq('Hello there')
    end

    it 'does not prefix the name twice' do
      expect(described_class.reply_with_show_name("Melorita\nHello there", { ai_show_name: 'Melorita' }))
        .to eq("Melorita\nHello there")
    end
  end
end
