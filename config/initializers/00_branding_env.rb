# Default sender for mails, built from APP_NAME and SUPPORT_EMAIL. MAILER_SENDER_EMAIL still wins when set.
require Rails.root.join('lib/branding_env').to_s

ENV['MAILER_SENDER_EMAIL'] = BrandingEnv.sender_email if ENV['MAILER_SENDER_EMAIL'].blank?
