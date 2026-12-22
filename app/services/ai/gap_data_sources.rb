require 'net/http'

# Finds JSON/API URLs an account already knows about (URL knowledge sources, indexed pages, an admin-pasted URL),
# fetches them through the SSRF guard and builds compact samples, so the gap analyzer can draft an API spoke.
module Ai
  class GapDataSources
    MAX_BYTES = 1_500_000
    MAX_CANDIDATES = 3
    SAMPLE_RECORDS = 2
    SAMPLE_CHARS = 600
    UA = 'Mozilla/5.0 (compatible; RAGGapAnalyzer/1.0)'.freeze
    API_HINT = %r{\.json(?:\z|[?#])|/api/|/v\d+/}i

    def self.fetch_json(url, account_id:, redirects: 2)
      return nil unless AiTools::SpokeUrlGuard.allowed?(url, account_id: account_id, use_allowlist: false)

      uri = URI.parse(url)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = 5
      http.read_timeout = 15
      response = http.request(Net::HTTP::Get.new(uri.request_uri, 'User-Agent' => UA, 'Accept' => 'application/json'))
      if response.is_a?(Net::HTTPRedirection) && redirects.positive?
        return fetch_json(URI.join(url, response['location'].to_s).to_s, account_id: account_id, redirects: redirects - 1)
      end
      return nil unless response.is_a?(Net::HTTPSuccess)

      body = response.body.to_s
      { 'bytes' => body.bytesize, 'data' => JSON.parse(body.byteslice(0, MAX_BYTES).to_s.scrub) }
    rescue StandardError
      nil
    end

    # Placeholder query values cannot be sent as-is; drop query params that still contain {placeholders}.
    def self.without_placeholders(url)
      base, query = url.to_s.split('?', 2)
      kept = query.to_s.split('&').grep_v(/\{[^}]*\}/)
      kept.empty? ? base : "#{base}?#{kept.join('&')}"
    end

    def initialize(account_id, extra_url: nil)
      @account_id = account_id
      @extra_url = extra_url.to_s.strip
    end

    def samples
      @samples ||= candidate_urls.filter_map { |url| sample(url) }.first(MAX_CANDIDATES)
    end

    private

    def candidate_urls
      urls = []
      urls << @extra_url if @extra_url.match?(%r{\Ahttps?://}i)
      urls.concat(source_urls)
      urls.concat(ledger_urls)
      urls.uniq.select { |url| url == @extra_url || url.match?(API_HINT) }
    end

    def source_urls
      AiToolsRagSource.where(account_id: @account_id).filter_map do |row|
        config = row.value.presence || row.default_value
        config['url'].to_s if config.is_a?(Hash) && config['source_type'] == 'url'
      end
    end

    def ledger_urls
      sql = ActiveRecord::Base.sanitize_sql_array(['SELECT url FROM ai_tools_rag_pages WHERE account_id = :a LIMIT 1000', { a: @account_id }])
      ActiveRecord::Base.connection.select_values(sql).map(&:to_s)
    end

    def sample(url)
      return nil unless url.match?(%r{\Ahttps?://}i)

      fetched = self.class.fetch_json(url, account_id: @account_id)
      return nil unless fetched

      records, keys = describe(fetched['data'])
      { 'url' => url, 'bytes' => fetched['bytes'], 'records' => records.size, 'keys' => keys,
        'sample' => records.first(SAMPLE_RECORDS).to_json.first(SAMPLE_CHARS) }
    end

    # Returns [records, key names]. A top-level array, or the first array inside a top-level object, is the record list.
    def describe(data)
      list = data if data.is_a?(Array)
      list ||= data.values.find { |v| v.is_a?(Array) } if data.is_a?(Hash)
      list ||= [data]
      first = list.first
      [list, first.is_a?(Hash) ? first.keys.first(30) : []]
    end
  end
end
