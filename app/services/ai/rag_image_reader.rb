require 'net/http'
require 'uri'
require 'base64'
require 'digest'

# Reads a RAG page image: returns alt/caption text when available (and vision is not
# forced), otherwise sends the image to the account's `vision` model. Applies SSRF, size,
# content-type and per-page limits, and caches descriptions so unchanged images are not
# re-sent on later re-index runs.
module Ai
  class RagImageReader
    UA = 'Mozilla/5.0 (compatible; RAGImageReader/1.0)'.freeze
    IMAGE_CONTENT_TYPES = %w[image/png image/jpeg image/webp image/gif image/bmp].freeze
    CACHE_TTL = 30.days

    attr_reader :settings

    def initialize(cfg:, account_id:, settings: {})
      @cfg = cfg
      @account_id = account_id
      @settings = settings
    end

    # => description text, or nil when the image is skipped / produces nothing.
    def describe(url:, alt:, title: nil)
      return nil unless @settings['enabled'] && @settings['mode'] != 'off'

      mode = @settings['mode'].to_s
      alt_text = [alt, title].map { |v| v.to_s.strip }.find(&:present?)
      return alt_text if mode == 'alt'
      return alt_text if alt_text.present? && @settings['include_alt_text'] && !vision_required?(mode)

      vision(url, alt_text)
    end

    private

    def vision_required?(mode)
      mode == 'vision'
    end

    def vision(url, alt_text)
      fetched = fetch_image(url)
      return alt_text unless fetched

      model = (@model ||= Ai::RagImageSettings.model_for(@account_id))
      key = cache_key_for(model, fetched[:digest])
      cached = cached_description(key)
      return cached if cached.present?

      AiTools::RagReindexQuota.ensure_available!(
        @account_id, message: 'Not enough AI credits to read images. Please top up AI credits and try again.'
      )
      text = call_vision(fetched, model).presence
      store_description(key, text) if text.present?
      text || alt_text
    rescue AiTools::Limits::LimitError
      raise
    rescue StandardError => e
      Rails.logger.warn("[Ai::RagImageReader] vision failed for #{url}: #{e.class} #{e.message}")
      alt_text
    end

    # Cache by image bytes + model + prompt, so the same image is only sent once and changing
    # the model or prompt invalidates the old description.
    def cache_key_for(model, digest)
      prompt = Digest::SHA256.hexdigest(@settings['prompt'].to_s)[0, 16]
      "ai/rag_image_reader/#{model}/#{prompt}/#{digest}"
    end

    def cached_description(key)
      if $alfred
        $alfred.with { |redis| redis.get(key) }
      else
        Rails.cache.read(key)
      end
    rescue StandardError
      Rails.cache.read(key)
    end

    def store_description(key, text)
      if $alfred
        $alfred.with { |redis| redis.setex(key, CACHE_TTL.to_i, text) }
      else
        Rails.cache.write(key, text, expires_in: CACHE_TTL)
      end
    rescue StandardError
      Rails.cache.write(key, text, expires_in: CACHE_TTL)
    end

    def call_vision(fetched, model)
      client = Ai::LlmClients.for(@cfg, 'vision', debug: @cfg[:settings]['is_debug'] == true, account_id: @account_id)
      body = {
        model: model.to_s,
        messages: [{ role: 'user', content: [
          { type: 'text', text: "#{@settings['prompt']}\n\nWrite descriptions in English; keep visible text in its original language." },
          { type: 'image_url', image_url: { url: "data:#{fetched[:content_type]};base64,#{fetched[:base64]}" } }
        ] }]
      }
      text = client.chat(body).dig('choices', 0, 'message', 'content').to_s.strip
      text.presence
    end

    # --- Fetch / guards ---------------------------------------------------------

    def fetch_image(url)
      return nil unless public_host?(url)

      response = http_get(url)
      return nil unless response

      type = response['content-type'].to_s.split(';').first.downcase
      return nil unless IMAGE_CONTENT_TYPES.include?(type)

      bytes = response.body.to_s.b
      size = bytes.bytesize
      return nil if size < @settings['min_image_bytes'].to_i || size > @settings['max_image_bytes'].to_i

      { content_type: type, base64: Base64.strict_encode64(bytes), digest: Digest::SHA256.hexdigest(bytes) }
    rescue StandardError
      nil
    end

    def http_get(url)
      uri = URI.parse(url)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = 5
      http.read_timeout = 15
      request = Net::HTTP::Get.new(uri.request_uri, 'User-Agent' => UA,
                                                    'Accept' => IMAGE_CONTENT_TYPES.join(', '))
      http.request(request)
    rescue StandardError
      nil
    end

    def public_host?(raw)
      m = %r{^https?://([^/?#:@]+)(:\d+)?(/|$|\?|#)}i.match(raw.to_s.strip)
      return false unless m

      h = m[1].downcase.delete_suffix('.')
      h.include?('.') && h !~ /^[0-9.x]+$/i && h !~ /\.(local|localhost|internal|lan|home|corp|docker)$/
    end
  end
end
