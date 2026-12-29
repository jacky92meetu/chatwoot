require 'rails_helper'

describe BrandingEnv do
  around do |example|
    keys = %w[APP_NAME WEBSITE_URL SUPPORT_EMAIL]
    saved = ENV.to_h.slice(*keys)
    keys.each { |k| ENV.delete(k) }
    example.run
  ensure
    keys.each { |k| ENV.delete(k) }
    saved.each { |k, v| ENV[k] = v }
  end

  describe '.value_for' do
    it 'defaults the name to AI Personal Support System' do
      expect(described_class.value_for('INSTALLATION_NAME')).to eq('AI Personal Support System')
      expect(described_class.value_for('BRAND_NAME')).to eq('AI Personal Support System')
    end

    it 'uses APP_NAME and WEBSITE_URL from the environment' do
      ENV['APP_NAME'] = 'Acme Desk'
      ENV['WEBSITE_URL'] = 'https://acme.example/'

      expect(described_class.value_for('INSTALLATION_NAME')).to eq('Acme Desk')
      expect(described_class.value_for('BRAND_URL')).to eq('https://acme.example')
      expect(described_class.value_for('WIDGET_BRAND_URL')).to eq('https://acme.example')
      expect(described_class.value_for('TERMS_URL')).to eq('https://acme.example/terms')
      expect(described_class.value_for('PRIVACY_URL')).to eq('https://acme.example/privacy')
    end

    it 'defaults the website to localhost:8888' do
      expect(described_class.value_for('BRAND_URL')).to eq('http://localhost:8888')
    end

    it 'returns nil for keys that are not branding' do
      expect(described_class.value_for('ENABLE_ACCOUNT_SIGNUP')).to be_nil
    end
  end

  describe '.sender_email' do
    it 'builds the default sender from the name and support email' do
      expect(described_class.sender_email).to eq('AI Personal Support System <support@local.host>')
    end

    it 'uses SUPPORT_EMAIL when set' do
      ENV['APP_NAME'] = 'Acme Desk'
      ENV['SUPPORT_EMAIL'] = 'help@acme.example'

      expect(described_class.sender_email).to eq('Acme Desk <help@acme.example>')
    end
  end

  describe 'GlobalConfig' do
    before { GlobalConfig.clear_cache }

    it 'serves the branding value even when the database still holds the old one' do
      InstallationConfig.where(name: 'INSTALLATION_NAME').first_or_create(value: 'Chatwoot')
      ENV['APP_NAME'] = 'Acme Desk'

      expect(GlobalConfig.get('INSTALLATION_NAME')['INSTALLATION_NAME']).to eq('Acme Desk')
    end
  end
end
