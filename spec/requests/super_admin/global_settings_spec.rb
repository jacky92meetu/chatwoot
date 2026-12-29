require 'rails_helper'

RSpec.describe 'Super Admin global settings', type: :request do
  let(:super_admin) { create(:super_admin) }
  let(:keys) { %w[OPENROUTER_API_KEY APP_NAME SYSTEM_CURRENCY MAILER_SENDER_EMAIL SMTP_ADDRESS SMTP_PORT] }

  around do |example|
    env = keys.index_with { |key| ENV.fetch(key, nil) }
    state = RUNTIME_SETTINGS_STATE.dup
    smtp = ActionMailer::Base.smtp_settings
    RUNTIME_SETTINGS_STATE.replace(defaults: state[:defaults])
    Redis::Alfred.delete(RuntimeSettings::VERSION_KEY)
    example.run
  ensure
    env.each { |key, value| ENV[key] = value }
    ActionMailer::Base.smtp_settings = smtp
    RUNTIME_SETTINGS_STATE.replace(state)
    Redis::Alfred.delete(RuntimeSettings::VERSION_KEY)
    GlobalConfig.clear_cache
  end

  def save_setting(key, value)
    patch "/super_admin/global_settings/#{key}", params: { value: value }
  end

  it 'requires a super admin' do
    save_setting('APP_NAME', 'Intruder')

    expect(response).to redirect_to(%r{/super_admin/sign_in})
    expect(RuntimeSettings.overrides).to be_empty
  end

  context 'when signed in' do
    before { sign_in(super_admin, scope: :super_admin) }

    it 'applies an override to ENV and falls back to the ENV value on reset' do
      save_setting('SYSTEM_CURRENCY', 'sgd')
      expect(SystemCurrency.code).to eq('SGD')

      delete '/super_admin/global_settings/SYSTEM_CURRENCY'
      expect(ENV.fetch('SYSTEM_CURRENCY', nil)).to eq(RuntimeSettings.default_for('SYSTEM_CURRENCY'))
    end

    it 'keeps secrets encrypted, hidden and unchanged by a blank save' do
      save_setting('OPENROUTER_API_KEY', 'sk-test-runtime-secret')
      save_setting('OPENROUTER_API_KEY', '')

      expect(ENV.fetch('OPENROUTER_API_KEY')).to eq('sk-test-runtime-secret')
      expect(InstallationConfig.find_by!(name: RuntimeSettings::CONFIG_NAME).value).not_to include('sk-test-runtime-secret')
      get '/super_admin/global_settings'
      expect(response.body).to include('OPENROUTER_API_KEY')
      expect(response.body).not_to include('sk-test-runtime-secret')
    end

    it 'lists variables missing from .env.example and masks read-only secrets' do
      with_modified_env STORAGE_SECRET_ACCESS_KEY: 'readonly-secret-value' do
        get '/super_admin/global_settings'
      end

      expect(response.body).to include('STORAGE_SECRET_ACCESS_KEY', 'RATE_LIMIT_AGENT_CREATE')
      expect(response.body).not_to include('readonly-secret-value')
    end

    it 'shows the ENV and default values next to the value in use' do
      RUNTIME_SETTINGS_STATE[:defaults] = RUNTIME_SETTINGS_STATE[:defaults]
                                          .merge('SMTP_ADDRESS' => 'env.smtp.test', 'SMTP_PASSWORD' => 'env-smtp-secret')
      save_setting('SMTP_ADDRESS', 'dashboard.smtp.test')

      get '/super_admin/global_settings'

      row = Nokogiri::HTML(response.body).at_css('tr[data-settings-row^="smtp_address "]')
      expect(row.text.squish).to include('dashboard.smtp.test from Dashboard env.smtp.test None (mail is sent with sendmail)')
      expect(response.body).not_to include('env-smtp-secret')
    end

    it 'rejects unknown keys and invalid values' do
      save_setting('SECRET_KEY_BASE', 'x')
      save_setting('SMTP_PORT', 'abc')

      expect(RuntimeSettings.overrides).to be_empty
      expect(flash[:alert]).to eq('Invalid value for SMTP_PORT.')
    end

    it 'reloads mail settings and branding that were read at boot' do
      save_setting('SMTP_ADDRESS', 'smtp.example.test')
      save_setting('MAILER_SENDER_EMAIL', 'Desk <desk@example.test>')
      save_setting('APP_NAME', 'Runtime Desk')

      expect(ActionMailer::Base.smtp_settings[:address]).to eq('smtp.example.test')
      expect(ApplicationMailer.new.send(:compute_default, ApplicationMailer.default[:from])).to eq('Desk <desk@example.test>')
      expect(GlobalConfig.get('INSTALLATION_NAME')['INSTALLATION_NAME']).to eq('Runtime Desk')
    end

    it 'is picked up by another process when the version changes' do
      RuntimeSettings.refresh!
      InstallationConfig.create!(name: RuntimeSettings::CONFIG_NAME, value: { APP_NAME: 'From Worker' }.to_json)
      Redis::Alfred.set(RuntimeSettings::VERSION_KEY, 'changed-elsewhere')

      Rails.application.executor.wrap { expect(ENV.fetch('APP_NAME')).to eq('From Worker') }
    end
  end
end
