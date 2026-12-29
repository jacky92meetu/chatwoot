require_relative 'runtime_settings_registry'
require_relative 'branding_env'
require_relative 'smtp_env'

# Per-process state, kept outside the module so a development code reload does not lose the ENV defaults.
RUNTIME_SETTINGS_STATE = {} unless defined?(RUNTIME_SETTINGS_STATE) # rubocop:disable Style/MutableConstant

# Lays the Super Admin "Global Settings" overrides over ENV, so existing ENV readers see them without a restart.
# Every web and worker process compares a Redis version before each request/job and reloads when it changed.
module RuntimeSettings
  CONFIG_NAME = 'RUNTIME_ENV_OVERRIDES'.freeze
  VERSION_KEY = 'RUNTIME_SETTINGS_VERSION'.freeze
  SENDER_KEYS = %w[APP_NAME SUPPORT_EMAIL MAILER_SENDER_EMAIL].freeze
  # JUDOSCALE_URL carries its token in the path.
  SECRET_NAME = /KEY|SECRET|PASSWORD|TOKEN|SALT|DSN|CREDENTIALS|JUDOSCALE_URL/
  LOCK = Mutex.new

  class InvalidError < StandardError; end

  class << self
    # Must run at boot before anything rewrites ENV: these are the values a reset falls back to.
    def capture_defaults!
      state[:defaults] ||= RuntimeSettingsRegistry::SETTINGS.keys.index_with { |key| ENV.fetch(key, nil) }.freeze
      derive_sender!
    end

    def default_for(key)
      state[:defaults][key]
    end

    def overrides
      stored.each_with_object({}) do |(key, value), result|
        setting = RuntimeSettingsRegistry::SETTINGS[key]
        next unless setting

        result[key] = setting.secret ? encryptor.decrypt_and_verify(value) : value
      rescue ActiveSupport::MessageEncryptor::InvalidMessage
        Rails.logger.error("RuntimeSettings: cannot decrypt #{key}; using the ENV value. Save it again.")
      end
    end

    # A blank value removes the override, except for secrets where it keeps the stored one.
    def set(key, value)
      setting = fetch_setting(key)
      value = value.to_s.strip
      return if value.empty? && setting.secret
      return reset(key) if value.empty?

      value = setting.coerce(value) || raise(InvalidError, "Invalid value for #{key}.")
      save!(stored.merge(key => setting.secret ? encryptor.encrypt_and_sign(value) : value))
    end

    def reset(key)
      fetch_setting(key)
      save!(stored.except(key))
    end

    def refresh!
      version = Redis::Alfred.get(VERSION_KEY)
      return if state.key?(:version) && state[:version] == version

      LOCK.synchronize do
        apply!(overrides)
        state[:version] = version
      end
    rescue StandardError => e
      # Expected while the database or Redis is not available yet (asset build, db:prepare).
      Rails.logger.warn("RuntimeSettings: not applied (#{e.class}: #{e.message})")
    end

    def readonly_keys
      example = Rails.root.join('.env.example')
      names = example.exist? ? example.read.scan(/^#? ?([A-Z][A-Z0-9_]+)=/).flatten : []
      (names + RuntimeSettingsRegistry::EXTRA_READONLY_KEYS).uniq.sort - RuntimeSettingsRegistry::SETTINGS.keys
    end

    def secret_value?(key, value)
      RuntimeSettingsRegistry::SETTINGS[key]&.secret || key.match?(SECRET_NAME) || value.to_s.match?(%r{://[^/\s]*@})
    end

    private

    def state
      RUNTIME_SETTINGS_STATE
    end

    def fetch_setting(key)
      RuntimeSettingsRegistry::SETTINGS[key] || raise(InvalidError, "#{key} cannot be changed here.")
    end

    def stored
      JSON.parse(InstallationConfig.find_by(name: CONFIG_NAME)&.value.presence || '{}')
    end

    def save!(values)
      record = InstallationConfig.find_or_initialize_by(name: CONFIG_NAME)
      record.update!(value: values.to_json, locked: true)
      Redis::Alfred.set(VERSION_KEY, SecureRandom.hex(8))
      refresh!
      GlobalConfig.clear_cache
    end

    def apply!(values)
      previous = state[:applied] || {}
      changed = (previous.keys | values.keys).reject { |key| previous[key] == values[key] }
      changed.each { |key| ENV[key] = values.key?(key) ? values[key] : default_for(key) }
      state[:applied] = values
      reload_consumers(changed)
    end

    # Refreshes whatever read its ENV value once at boot.
    def reload_consumers(changed)
      if changed.intersect?(SENDER_KEYS)
        ENV['MAILER_SENDER_EMAIL'] = state[:applied]['MAILER_SENDER_EMAIL'] || default_for('MAILER_SENDER_EMAIL')
        derive_sender!
      end
      SmtpEnv.apply! if changed.any? { |key| key.start_with?('SMTP_') }
      Stripe.api_key = ENV.fetch('STRIPE_SECRET_KEY', nil) if changed.include?('STRIPE_SECRET_KEY') && defined?(Stripe)
    end

    def derive_sender!
      ENV['MAILER_SENDER_EMAIL'] = BrandingEnv.sender_email if ENV['MAILER_SENDER_EMAIL'].blank?
    end

    def encryptor
      ActiveSupport::MessageEncryptor.new(Rails.application.key_generator.generate_key('runtime_settings', 32))
    end
  end
end
