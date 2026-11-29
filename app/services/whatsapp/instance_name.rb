class Whatsapp::InstanceName
  def self.build(account_id, hint)
    slug = hint.to_s.parameterize.presence || 'wa'
    slug = slug[0, 24]
    "acct#{account_id}-#{slug}-#{SecureRandom.hex(3)}"
  end
end
