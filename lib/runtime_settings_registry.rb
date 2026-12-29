require_relative 'branding_env'

# The ENV variables that Super Admin > Global Settings can override without a restart.
# Only add a key whose readers look at ENV at call time, or that RuntimeSettings#reload_consumers handles.
# `default` is what the code uses when the variable is not set (a lambda when it comes from app code).
module RuntimeSettingsRegistry
  PATTERNS = {
    integer: /\A\d+\z/,
    currency: /\A[A-Z]{3}\z/,
    url: %r{\Ahttps?://[^\s/]+\S*\z},
    string: /\A[^\r\n\0]*\z/
  }.freeze

  Setting = Struct.new(:key, :group, :type, :secret, :options, :help, :default, keyword_init: true) do
    # The value to store, or nil when it is not valid for this type.
    def coerce(value)
      value = value.upcase if type == :currency
      value if valid?(value)
    end

    def default_value
      default.respond_to?(:call) ? default.call : default
    end

    private

    def valid?(value)
      case type
      when :number then value.match?(/\A\d+(\.\d+)?\z/) && value.to_f.positive?
      when :boolean then %w[true false].include?(value)
      when :select then options.include?(value)
      else value.match?(PATTERNS.fetch(type))
      end
    end
  end

  def self.setting(group, key, type = :string, **extra)
    Setting.new(key: key, group: group, type: type, secret: false, **extra)
  end

  SETTINGS = [
    setting('Branding', 'APP_NAME', default: BrandingEnv::DEFAULT_NAME, help: 'Product name customers see.'),
    setting('Branding', 'WEBSITE_URL', :url, default: BrandingEnv::DEFAULT_WEBSITE,
                                             help: 'Marketing website, used for brand, terms and privacy links.'),
    setting('Branding', 'SUPPORT_EMAIL', default: BrandingEnv::DEFAULT_SUPPORT_EMAIL,
                                         help: 'Support address, also used to build the default mail sender.'),
    setting('Billing', 'SYSTEM_CURRENCY', :currency, default: 'MYR',
                                                     help: 'Stored prices and invoices are NOT converted when this changes.'),
    setting('Billing', 'USD_EXCHANGE_RATE', :number,
            default: -> { SystemCurrency.code == 'MYR' ? SystemCurrency::DEFAULT_MYR_RATE : 1.0 },
            help: 'Only used when the daily rate cannot be fetched.'),
    setting('Billing', 'STRIPE_SECRET_KEY', secret: true),
    setting('Billing', 'STRIPE_WEBHOOK_SECRET', secret: true),
    setting('AI', 'OPENROUTER_API_KEY', secret: true),
    setting('AI', 'OPENROUTER_BASE_URL', :url, default: -> { Ai::OpenRouter::DEFAULT_BASE_URL }),
    setting('AI', 'PII_GUARD_URL', :url, default: 'http://pii-guard:8000/redact'),
    setting('AI', 'AI_OPENROUTER_RATE_LIMIT', :boolean, default: 'true', help: 'Default for accounts without their own rate limit.'),
    setting('AI', 'AI_OPENROUTER_RPM', :integer, default: -> { Ai::RateLimitSettings::DEFAULTS['requests_per_minute'] },
                                                 help: 'Requests per minute per account.'),
    setting('AI', 'AI_OPENROUTER_CONCURRENCY', :integer, default: -> { Ai::RateLimitSettings::DEFAULTS['max_concurrent'] },
                                                         help: 'Concurrent requests per account.'),
    setting('AI', 'AI_TOOLS_TEMPLATE_ACCOUNT_ID', :integer, default: '1'),
    setting('WhatsApp', 'EVOLUTION_API_URL', :url),
    setting('WhatsApp', 'EVOLUTION_API_KEY', secret: true, help: 'Must match the key configured in the Evolution API container.'),
    setting('WhatsApp', 'WHATSAPP_EVOLUTION_WEBHOOK_BASE', :url, default: 'http://evolution-api:8080',
                                                                 help: 'Applies to connections provisioned from now on.'),
    setting('WhatsApp', 'WHATSAPP_CHATWOOT_INTERNAL_URL', :url, default: 'http://chatwoot:3000',
                                                                help: 'Applies to connections provisioned from now on.'),
    setting('WhatsApp', 'WHATSAPP_TEMPLATE_ACCOUNT_ID', :integer, default: '1'),
    setting('WhatsApp', 'WHATSAPP_TEMPLATE_INBOX_ID', :integer, default: 'First API inbox of the template account'),
    setting('Website', 'NETLIFY_BUILD_HOOK_URL', :url, secret: true),
    setting('Email', 'MAILER_SENDER_EMAIL', default: -> { BrandingEnv.sender_email }, help: 'For example: Support <support@example.com>'),
    setting('Email', 'SMTP_ADDRESS', default: 'None (mail is sent with sendmail)'),
    setting('Email', 'SMTP_PORT', :integer, default: '587'),
    setting('Email', 'SMTP_DOMAIN', default: 'localhost.localdomain'),
    setting('Email', 'SMTP_USERNAME'),
    setting('Email', 'SMTP_PASSWORD', secret: true),
    setting('Email', 'SMTP_AUTHENTICATION', :select, options: %w[plain login cram_md5]),
    setting('Email', 'SMTP_ENABLE_STARTTLS_AUTO', :boolean, default: 'true'),
    setting('Email', 'SMTP_TLS', :boolean, default: 'false'),
    setting('Email', 'SMTP_SSL', :boolean, default: 'false'),
    setting('Email', 'SMTP_OPENSSL_VERIFY_MODE', :select, options: %w[none peer client_once fail_if_no_peer_cert], default: 'peer'),
    setting('Email', 'SMTP_OPEN_TIMEOUT', :integer, default: '5 (15 for email inboxes)'),
    setting('Email', 'SMTP_READ_TIMEOUT', :integer, default: '5 (30 for email inboxes)')
  ].index_by(&:key).freeze

  # Read by the code but not listed in .env.example; shown read-only.
  EXTRA_READONLY_KEYS = %w[
    ACTION_CABLE_ALLOWED_REQUEST_ORIGINS ACTIVE_STORAGE_LOCAL_PATH AUTO_ASSIGNMENT_BULK_LIMIT
    AZURE_STORAGE_ACCESS_KEY AZURE_STORAGE_ACCOUNT_NAME AZURE_STORAGE_BLOB_HOST AZURE_STORAGE_CONTAINER BUNDLE_GEMFILE
    CHATWOOT_HUB_URL CODESPACES CONTACT_PRESENCE_DURATION CONVERSATION_MESSAGE_PER_MINUTE_LIMIT
    CONVERSATION_RESULTS_PER_PAGE CW_EDITION DB_POOL_REAPING_FREQUENCY DISABLE_ENTERPRISE DISABLE_MINI_PROFILER
    DISABLE_SENTRY_PII DISABLE_TELEMETRY EMAIL_CHANNEL_MIGRATION ENABLE_ACCOUNT_SEEDING ENABLE_API_CORS
    ENABLE_INBOX_EVENTS ENABLE_SENTRY_TRANSACTIONS GCS_BUCKET GCS_CREDENTIALS GCS_PROJECT HEROKU_SLUG_COMMIT
    INSTALLATION_CONFIG INSTALLATION_ENV INSTALLATION_NAME IP_LOOKUP_BASE_URL JUDOSCALE_URL MAX_USER_SESSIONS
    NEW_RELIC_AGENT_ENABLED NEW_RELIC_APPLICATION_LOGGING_DECORATING_ENABLED
    NEW_RELIC_APPLICATION_LOGGING_FORWARDING_ENABLED NEW_RELIC_APP_NAME NEW_RELIC_LOG_LEVEL PIDFILE PORT POSTGRES_PORT
    PRESENCE_DURATION RAILS_MASTER_KEY RAILS_MIN_THREADS RAILS_SERVE_STATIC_FILES RATE_LIMIT_AGENT_CREATE
    RATE_LIMIT_AGENT_DELETE RATE_LIMIT_CONTACT_SEARCH RATE_LIMIT_CONVERSATIONS_META RATE_LIMIT_CONVERSATION_DELETE
    RATE_LIMIT_CONVERSATION_TRANSCRIPT RATE_LIMIT_REPORTS_API_ACCOUNT_LEVEL RATE_LIMIT_REPORTS_API_USER_LEVEL
    RATE_LIMIT_REPORTS_DRILLDOWN_API_USER_LEVEL REDIS_DISABLE_CLIENT_COMMAND SAFE_FETCH_ALLOW_PRIVATE_NETWORK
    SENTRY_FRONTEND_DSN STORAGE_ACCESS_KEY_ID STORAGE_BUCKET_NAME STORAGE_ENDPOINT STORAGE_FORCE_PATH_STYLE
    STORAGE_REGION STORAGE_SECRET_ACCESS_KEY VOICE_CALL_STUN_URLS WEB_CONCURRENCY WHATSAPP_CLOUD_BASE_URL
    WHATSAPP_MEDIA_UPLOAD_STRATEGY
  ].freeze
end
