# Superadmin-only RAG video/audio understanding settings, stored under the
# account's `rag_engine` hub configuration as `media`.
module Ai
  class RagMediaSettings
    NAME = 'media'.freeze
    DEFAULT_MODEL = 'google/gemini-2.5-flash-lite'.freeze
    DEFAULT_PROMPT = 'Transcribe all spoken words and describe the important visual or audio content. Include on-screen text, products, people, actions, and any support-relevant details.'

    DEFAULTS = {
      'video_enabled' => false,
      'audio_enabled' => false,
      'max_media_per_page' => 3,
      'max_media_bytes' => 26_214_400,
      'prompt' => DEFAULT_PROMPT
    }.freeze

    class InvalidError < StandardError; end

    class << self
      def settings_for(account_id)
        values = stored(account_id).to_h.slice(*DEFAULTS.keys)
        DEFAULTS.merge(values.to_h do |key, value|
          cast = case DEFAULTS[key]
                 when Integer then value.to_i.positive? ? value.to_i : DEFAULTS[key]
                 when TrueClass, FalseClass then ActiveModel::Type::Boolean.new.cast(value) == true
                 else value.to_s.presence || DEFAULTS[key]
                 end
          [key, cast]
        end)
      end

      def payload(account_id)
        { media: settings_for(account_id), default_model: DEFAULT_MODEL }
      end

      def enabled_for?(account_id, kind)
        key = kind.to_s == 'audio' ? 'audio_enabled' : 'video_enabled'
        settings_for(account_id)[key] == true
      end

      def model_for(account_id)
        role_model = Ai::ModelProviders.roles(account_id)['media'].to_h['model'].to_s.strip
        role_model.presence || DEFAULT_MODEL
      end

      def update!(account_id, params)
        input = (params.respond_to?(:to_unsafe_h) ? params.to_unsafe_h : params.to_h).stringify_keys.slice(*DEFAULTS.keys)
        raise InvalidError, 'No media settings supplied.' if input.empty?

        settings = settings_for(account_id).merge(validate!(input))
        write!(account_id, settings)
        payload(account_id)
      end

      private

      def engine_row(account_id)
        AiToolsHubConfig.find_by(account_id: account_id, config_type: 'rag_engine', is_active: true)
      end

      def stored(account_id)
        row = engine_row(account_id)
        return {} unless row

        (row.value.presence || row.default_value).to_h[NAME].to_h
      end

      def write!(account_id, settings)
        row = engine_row(account_id)
        raise InvalidError, 'This account has no RAG engine configuration yet.' unless row

        value = (row.value.presence || row.default_value).to_h.dup
        value[NAME] = settings
        row.update!(value: value)
      end

      def validate!(input)
        settings = {}.with_indifferent_access
        %w[video_enabled audio_enabled].each do |key|
          settings[key] = ActiveModel::Type::Boolean.new.cast(input[key]) == true if input.key?(key)
        end
        if input.key?('max_media_per_page')
          settings['max_media_per_page'] = integer(input['max_media_per_page'], 1, 50, 'max_media_per_page')
        end
        if input.key?('max_media_bytes')
          settings['max_media_bytes'] = integer(input['max_media_bytes'], 1024, 104_857_600, 'max_media_bytes')
        end
        if input.key?('prompt')
          prompt = input['prompt'].to_s.strip
          raise InvalidError, 'Media prompt cannot be blank.' if prompt.blank?
          raise InvalidError, 'Media prompt is too long (maximum 2000 characters).' if prompt.length > 2000

          settings['prompt'] = prompt
        end
        settings
      end

      def integer(value, min, max, key)
        parsed = value.to_s.strip.match?(/\A\d+\z/) ? value.to_i : -1
        raise InvalidError, "#{key} must be a whole number from #{min} to #{max}." unless parsed.between?(min, max)

        parsed
      end
    end
  end
end
