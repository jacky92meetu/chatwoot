require 'base64'
require 'digest'

# Reads video/audio media for RAG indexing. YouTube URLs are sent directly to the
# multimodal model; direct media is fetched through SafeFetch and sent as a data URL.
module Ai
  class RagMediaReader
    CACHE_TTL = 30.days
    VIDEO_TYPES = %w[video/mp4 video/mpeg video/quicktime video/webm video/x-msvideo video/avi].freeze
    AUDIO_TYPES = %w[audio/mpeg audio/mp3 audio/wav audio/x-wav audio/mp4 audio/m4a audio/ogg audio/webm audio/aac audio/flac].freeze
    VIDEO_HOSTS = %w[youtube.com www.youtube.com m.youtube.com youtu.be youtube-nocookie.com www.youtube-nocookie.com
                     vimeo.com www.vimeo.com player.vimeo.com].freeze

    attr_reader :settings

    def initialize(cfg:, account_id:, settings: {})
      @cfg = cfg
      @account_id = account_id
      @settings = settings
    end

    def describe_url(url:, kind:, title: nil)
      kind = kind.to_s == 'audio' ? 'audio' : 'video'
      return nil unless enabled?(kind)

      if kind == 'video' && video_host?(url)
        media_url = normalize_youtube_url(url)
        return call_model(prompt_for(kind, title), { type: 'input_video', video_url: media_url },
                          cache_digest: Digest::SHA256.hexdigest(media_url))
      end

      fetched = fetch_media(url, kind)
      return nil unless fetched

      describe_fetched(fetched, kind, title)
    rescue AiTools::Limits::LimitError
      raise
    rescue StandardError => e
      Rails.logger.warn("[Ai::RagMediaReader] media failed for #{url}: #{e.class} #{e.message}")
      nil
    end

    def describe_bytes(bytes:, content_type:, filename:, kind: nil)
      kind ||= media_kind(content_type.to_s, filename.to_s)
      return nil unless kind && enabled?(kind)

      describe_fetched({ bytes: bytes.to_s.b, content_type: content_type.to_s, filename: filename.to_s },
                       kind, filename)
    rescue AiTools::Limits::LimitError
      raise
    rescue StandardError => e
      Rails.logger.warn("[Ai::RagMediaReader] media bytes failed: #{e.class} #{e.message}")
      nil
    end

    def enabled?(kind)
      key = kind.to_s == 'audio' ? 'audio_enabled' : 'video_enabled'
      @settings[key] == true
    end

    private

    def describe_fetched(fetched, kind, title)
      bytes = fetched[:bytes]
      return nil if bytes.blank? || bytes.bytesize > @settings['max_media_bytes'].to_i

      type = fetched[:content_type].to_s.downcase
      return nil if type.present? && !media_type?(kind, type)

      data = Base64.strict_encode64(bytes)
      content = if kind == 'audio'
                  { type: 'input_audio', input_audio: { data: data, format: audio_format(fetched[:filename], type) } }
                else
                  { type: 'input_video', video_url: "data:#{type.presence || 'video/mp4'};base64,#{data}" }
                end
      call_model(prompt_for(kind, title), content, cache_digest: Digest::SHA256.hexdigest(bytes))
    end

    def call_model(prompt, content, cache_digest:)
      model = Ai::RagMediaSettings.model_for(@account_id)
      key = cache_key(model, cache_digest)
      cached = cached_text(key)
      return cached if cached.present?

      AiTools::RagReindexQuota.ensure_available!(
        @account_id, message: 'Not enough AI credits to read media. Please top up AI credits and try again.'
      )
      client = Ai::LlmClients.for(@cfg, 'media', debug: @cfg.to_h[:settings].to_h['is_debug'] == true,
                                                  account_id: @account_id)
      data = client.responses(
        model: model,
        max_output_tokens: 2_500,
        temperature: 0,
        input: [{ role: 'user', content: [{ type: 'input_text', text: prompt }, content] }]
      )
      text = Ai::OpenRouter.response_text(data).presence
      store_text(key, text) if text.present?
      text
    end

    def prompt_for(kind, title)
      label = kind == 'audio' ? 'audio recording' : 'video'
      heading = title.to_s.strip.presence || "the #{label}"
      "#{@settings['prompt']}\n\nWrite descriptions in English; keep spoken words and visible text in their original language." \
        "\n\nMedia: #{heading}"
    end

    def fetch_media(raw_url, kind)
      return nil unless AiTools::SpokeUrlGuard.allowed?(raw_url, account_id: @account_id, use_allowlist: false)

      result = nil
      SafeFetch.fetch(raw_url, max_bytes: @settings['max_media_bytes'].to_i,
                                allowed_content_type_prefixes: kind == 'audio' ? ['audio/'] : ['video/'],
                                allowed_content_types: ['application/octet-stream'],
                                read_timeout: 30) do |response|
        result = { bytes: response.tempfile.read.to_s.b, content_type: response.content_type,
                   filename: response.filename.to_s }
      end
      result
    rescue StandardError => e
      Rails.logger.warn("[Ai::RagMediaReader] fetch failed for #{raw_url}: #{e.class} #{e.message}")
      nil
    end

    def media_kind(content_type, filename)
      return 'audio' if content_type.start_with?('audio/') || filename.match?(/\.(mp3|wav|m4a|aac|ogg|flac)\z/i)
      return 'video' if content_type.start_with?('video/') || filename.match?(/\.(mp4|m4v|mov|webm|avi)\z/i)

      nil
    end

    def media_type?(kind, type)
      (kind == 'audio' ? AUDIO_TYPES : VIDEO_TYPES).include?(type) || type == 'application/octet-stream'
    end

    def audio_format(filename, content_type)
      extension = File.extname(filename.to_s).delete_prefix('.').downcase
      return extension if %w[wav mp3 flac m4a ogg webm aac].include?(extension)

      { 'audio/mpeg' => 'mp3', 'audio/mp3' => 'mp3', 'audio/wav' => 'wav', 'audio/x-wav' => 'wav',
        'audio/mp4' => 'm4a', 'audio/m4a' => 'm4a', 'audio/ogg' => 'ogg', 'audio/webm' => 'webm',
        'audio/aac' => 'aac' }[content_type] || 'mp3'
    end

    def video_host?(url)
      URI.parse(url.to_s).host.to_s.downcase.in?(VIDEO_HOSTS)
    rescue URI::InvalidURIError
      false
    end

    def normalize_youtube_url(url)
      uri = URI.parse(url.to_s)
      return url.to_s unless uri.host.to_s.downcase.include?('youtube')

      id = uri.path[%r{/embed/([^/?#]+)}, 1] || uri.path[%r{/shorts/([^/?#]+)}, 1]
      id ? "https://www.youtube.com/watch?v=#{id}" : url.to_s
    rescue URI::InvalidURIError
      url.to_s
    end

    def cache_key(model, digest)
      "ai/rag_media_reader/#{model}/#{Digest::SHA256.hexdigest(@settings['prompt'].to_s)[0, 16]}/#{digest}"
    end

    def cached_text(key)
      if $alfred
        $alfred.with { |redis| redis.get(key) }
      else
        Rails.cache.read(key)
      end
    rescue StandardError
      Rails.cache.read(key)
    end

    def store_text(key, text)
      if $alfred
        $alfred.with { |redis| redis.setex(key, CACHE_TTL.to_i, text) }
      else
        Rails.cache.write(key, text, expires_in: CACHE_TTL)
      end
    rescue StandardError
      Rails.cache.write(key, text, expires_in: CACHE_TTL)
    end
  end
end
