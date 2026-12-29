# Default sender for mails, built from APP_NAME and SUPPORT_EMAIL. MAILER_SENDER_EMAIL still wins when set.
require Rails.root.join('lib/runtime_settings').to_s

RuntimeSettings.capture_defaults!

# Super Admin > Global Settings overrides: applied at boot, then checked before every request and job.
Rails.application.config.to_prepare { RuntimeSettings.refresh! }
Rails.application.executor.to_run { RuntimeSettings.refresh! }
