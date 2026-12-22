require 'rails_helper'

RSpec.describe Ai::HubConfig do
  let(:account) { create(:account) }

  before do
    AiToolsTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
  end

  def create_ai_bot_setting(attributes = {})
    AiToolsHubConfig.create!(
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
      allow(AiTools::SpokeUrlGuard).to receive(:allowed?).and_return(true)
      allow(AiTools::SpokeUrlGuard).to receive(:template_error).and_return(nil)
      import = AiToolsSpokeImport.create!(
        account: account, name: 'disabled-api', url: 'https://api.test/openapi.json',
        spec_type: 'openapi', is_active: false
      )
      spoke = AiToolsSpokeConfig.create!(
        account: account, name: 'imported_order', import_id: import.id, source: 'openapi',
        api_template: 'curl -X GET https://api.test/orders'
      )
      spoke.mark_verified!

      expect(described_class.load(account.id)[:spoke_configs]).not_to have_key('imported_order')
    end
  end

  describe '.load source lists' do
    it 'separates searchable, re-indexable and preserved sources' do
      active = AiToolsRagSource.create!(account: account, name: 'active', is_active: true,
                                    default_value: { 'source_type' => 'website', 'url' => 'https://example.com/active',
                                                     'enabled' => true, 'reindex_enabled' => true })
      frozen = AiToolsRagSource.create!(account: account, name: 'frozen', is_active: true,
                                    default_value: { 'source_type' => 'website', 'url' => 'https://example.com/frozen',
                                                     'enabled' => true, 'reindex_enabled' => false })
      inactive = AiToolsRagSource.create!(account: account, name: 'inactive', is_active: true,
                                      default_value: { 'source_type' => 'website', 'url' => 'https://example.com/inactive',
                                                       'enabled' => false, 'reindex_enabled' => true })
      file = AiToolsRagSource.create!(account: account, name: 'file', is_active: true,
                                  default_value: { 'source_type' => 'file', 'source_key' => 'file://keep' })
      cfg = described_class.load(account.id)
      keys = ->(list) { list.map { |s| s['source_key'] } }

      expect(keys.call(cfg[:sites])).to include('https://example.com/active', 'https://example.com/frozen')
      expect(keys.call(cfg[:sites])).not_to include('https://example.com/inactive')
      expect(keys.call(cfg[:reindex_sites])).to include('https://example.com/active')
      expect(keys.call(cfg[:reindex_sites])).not_to include('https://example.com/frozen', 'https://example.com/inactive')
      expect(cfg[:preserved_site_keys]).to include('https://example.com/frozen', 'https://example.com/inactive', 'file://keep')
      expect(cfg[:preserved_site_keys]).not_to include('https://example.com/active')
      expect([active, frozen, inactive, file]).to all(be_persisted)
    end

    it 'preserves file page keys from the ledger' do
      AiToolsRagSource.create!(account: account, name: 'file', is_active: true,
                           default_value: { 'source_type' => 'file', 'source_key' => 'file://keep' })
      AiToolsRagRun.connection.execute(
        'INSERT INTO ai_tools_rag_pages (account_id, url, site, content_hash, chunk_count) ' \
        "VALUES (#{account.id}, 'file://keep#page=1', 'file://keep#page=1', 'h', 1)"
      )

      expect(described_class.load(account.id)[:preserved_site_keys]).to include('file://keep', 'file://keep#page=1')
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
