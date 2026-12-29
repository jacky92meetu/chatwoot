# Customer-visible branding driven by ENV (APP_NAME, WEBSITE_URL, SUPPORT_EMAIL).
# Values here win over the installation_configs rows so a deploy can rebrand without touching the database.
module BrandingEnv
  DEFAULT_NAME = 'AI Personal Support System'.freeze
  DEFAULT_WEBSITE = 'http://localhost:8888'.freeze
  DEFAULT_SUPPORT_EMAIL = 'support@local.host'.freeze

  class << self
    def value_for(key)
      case key.to_s
      when 'INSTALLATION_NAME', 'BRAND_NAME' then name
      when 'BRAND_URL', 'WIDGET_BRAND_URL' then website
      when 'TERMS_URL' then "#{website}/terms"
      when 'PRIVACY_URL' then "#{website}/privacy"
      end
    end

    def sender_email
      "#{name} <#{ENV.fetch('SUPPORT_EMAIL', DEFAULT_SUPPORT_EMAIL).presence || DEFAULT_SUPPORT_EMAIL}>"
    end

    private

    def name
      ENV['APP_NAME'].presence || DEFAULT_NAME
    end

    def website
      (ENV['WEBSITE_URL'].presence || DEFAULT_WEBSITE).chomp('/')
    end
  end
end
