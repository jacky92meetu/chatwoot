# The currency customers are billed in and every money value is shown in (ENV SYSTEM_CURRENCY, default MYR).
# Package prices, invoices and payments are stored in this currency. LLM provider costs are stored in USD and
# converted for display with a daily rate; ENV USD_EXCHANGE_RATE is used when that rate cannot be fetched.
module SystemCurrency
  SYMBOLS = { 'MYR' => 'RM', 'USD' => '$', 'SGD' => 'S$', 'IDR' => 'Rp', 'EUR' => '€', 'GBP' => '£' }.freeze
  RATE_URL = 'https://api.frankfurter.dev/v1/latest'.freeze
  DEFAULT_MYR_RATE = 4.4

  class << self
    def code
      ENV['SYSTEM_CURRENCY'].to_s.strip.upcase.presence || 'USD'
    end

    def symbol(currency = code)
      SYMBOLS[currency] || "#{currency} "
    end

    # Units of the system currency per 1 USD.
    def usd_rate
      return 1.0 if code == 'USD'

      fetched_rate || env_rate || default_rate
    end

    def from_usd(amount)
      amount.to_f * usd_rate
    end

    def to_usd(amount)
      amount.to_f / usd_rate
    end

    def format(amount, precision: 2, currency: code)
      ActiveSupport::NumberHelper.number_to_currency(amount.to_d, unit: symbol(currency), precision: precision,
                                                                  format: '%u%n', negative_format: '-%u%n')
    end

    def format_usd(amount, precision: 4)
      format(from_usd(amount), precision: precision)
    end

    # For dashboard panels that convert USD provider costs in the browser.
    def client_payload
      { code: code, symbol: symbol, usd_rate: usd_rate }
    end

    private

    # Cached for a day; a failed fetch is retried after 10 minutes and the last good rate is used meanwhile.
    def fetched_rate
      currency = code
      key = "system_currency/usd_rate/#{currency}"
      cached = Rails.cache.read(key)
      return cached.positive? ? cached : Rails.cache.read("#{key}/last") if cached

      rate = fetch_rate(currency)
      Rails.cache.write(key, rate.to_f, expires_in: rate ? 1.day : 10.minutes)
      return Rails.cache.read("#{key}/last") unless rate

      Rails.cache.write("#{key}/last", rate)
      rate
    end

    def fetch_rate(currency)
      response = HTTParty.get(RATE_URL, query: { base: 'USD', symbols: currency }, timeout: 3)
      rate = response.parsed_response.dig('rates', currency).to_f if response.success?
      rate if rate&.positive?
    rescue StandardError => e
      Rails.logger.warn("SystemCurrency: could not fetch USD/#{currency} rate: #{e.message}")
      nil
    end

    def env_rate
      rate = ENV['USD_EXCHANGE_RATE'].to_f
      rate if rate.positive?
    end

    def default_rate
      return DEFAULT_MYR_RATE if code == 'MYR'

      Rails.logger.warn("SystemCurrency: no USD/#{code} rate, set USD_EXCHANGE_RATE")
      1.0
    end
  end
end
