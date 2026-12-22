# Per-account AI answer cache settings (`cacheEnabled`, `cacheExpiryHours`) stored as hub setting rows.
class Ai::CacheSettings
  DEFAULT_EXPIRY_HOURS = 168
  MAX_EXPIRY_HOURS = 8760

  class InvalidError < StandardError; end

  def initialize(account_id)
    @account_id = account_id
  end

  def payload
    { cache_enabled: value('cacheEnabled', true),
      cache_expiry_hours: value('cacheExpiryHours', DEFAULT_EXPIRY_HOURS),
      **Ai::QaCache.stats(@account_id) }
  end

  def update!(enabled: nil, expiry_hours: nil)
    unless expiry_hours.nil? || valid_hours?(expiry_hours)
      raise InvalidError, "Cache expiry must be a whole number of hours between 1 and #{MAX_EXPIRY_HOURS}"
    end

    save('cacheEnabled', ActiveModel::Type::Boolean.new.cast(enabled) == true) unless enabled.nil?
    save('cacheExpiryHours', expiry_hours.to_i) unless expiry_hours.nil?
    payload
  end

  def clear!
    cleared = Ai::QaCache.clear!(@account_id)
    payload.merge(cleared: cleared)
  end

  private

  def valid_hours?(hours)
    hours.to_s.match?(/\A\d+\z/) && hours.to_i.between?(1, MAX_EXPIRY_HOURS)
  end

  def save(name, setting_value)
    row = AiToolsHubConfig.find_or_initialize_by(account_id: @account_id, config_type: 'setting', name: name)
    config = { 'name' => name, 'type' => 'setting', 'value' => setting_value }
    row.update!(value: config, default_value: row.default_value.presence || config, is_active: true)
  end

  def value(name, default)
    row = AiToolsHubConfig.find_by(account_id: @account_id, config_type: 'setting', name: name, is_active: true)
    return default unless row

    (row.value.presence || row.default_value).to_h.fetch('value', default)
  end
end
