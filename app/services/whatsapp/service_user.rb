# Per-account service user used to give Evolution/WAHA a Chatwoot API token.
# The token is passed to the WhatsApp microservice and never exposed to agents.
class Whatsapp::ServiceUser
  EMAIL_DOMAIN = 'system.local'.freeze
  NAME = 'WhatsApp Service'.freeze

  def self.for(account)
    email = email_for(account)
    user = User.find_by(email: email) || create_user(account, email)
    AccountUser.find_or_create_by!(account: account, user: user) do |account_user|
      account_user.role = :administrator
    end
    user
  end

  def self.token(account)
    self.for(account).access_token.token
  end

  # One service user/token per Chatwoot account keeps Evolution/WAHA tokens
  # tenant-scoped instead of sharing a single global administrator.
  def self.email_for(account)
    "whatsapp-service-#{account.id}@#{EMAIL_DOMAIN}"
  end

  def self.create_user(account, email)
    User.new(
      name: "#{NAME} #{account.id}",
      email: email,
      password: "#{SecureRandom.hex(16)}Aa1!"
    ).tap do |user|
      user.skip_confirmation!
      user.save!
    end
  end
  private_class_method :create_user
end
