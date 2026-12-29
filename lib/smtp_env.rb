# Action Mailer SMTP options built from ENV; re-applied when Global Settings change them.
module SmtpEnv
  class << self
    def settings
      {
        address: ENV.fetch('SMTP_ADDRESS', 'localhost'),
        port: ENV.fetch('SMTP_PORT', 587),
        user_name: ENV.fetch('SMTP_USERNAME', nil),
        password: ENV.fetch('SMTP_PASSWORD', nil),
        enable_starttls_auto: boolean(ENV.fetch('SMTP_ENABLE_STARTTLS_AUTO', true))
      }.merge(optional_settings)
    end

    def apply!
      ActionMailer::Base.smtp_settings = settings
      return if Rails.env.test? || (Rails.env.development? && ENV.fetch('LETTER_OPENER', nil))

      ActionMailer::Base.delivery_method = ENV.fetch('SMTP_ADDRESS', nil).blank? ? :sendmail : :smtp
    end

    private

    def optional_settings
      {
        authentication: ENV['SMTP_AUTHENTICATION'].presence&.to_sym,
        domain: ENV['SMTP_DOMAIN'].presence,
        openssl_verify_mode: ENV['SMTP_OPENSSL_VERIFY_MODE'].presence,
        ssl: flag('SMTP_SSL'),
        tls: flag('SMTP_TLS'),
        open_timeout: ENV['SMTP_OPEN_TIMEOUT'].presence&.to_i,
        read_timeout: ENV['SMTP_READ_TIMEOUT'].presence&.to_i
      }.compact
    end

    def flag(name)
      value = ENV.fetch(name, nil)
      boolean(value) unless value.nil?
    end

    def boolean(value)
      ActiveModel::Type::Boolean.new.cast(value)
    end
  end
end
