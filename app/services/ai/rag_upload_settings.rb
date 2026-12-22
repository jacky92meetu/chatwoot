# Superadmin-only limits for local RAG document uploads, stored under the account's
# `rag_engine` hub configuration as `local_upload`.
module Ai
  class RagUploadSettings
    NAME = 'local_upload'.freeze

    DEFAULTS = {
      'max_file_bytes' => 10.megabytes,
      'max_text_bytes' => 2.megabytes
    }.freeze

    LIMITS = {
      'max_file_bytes' => [1.kilobyte, 25.megabytes],
      'max_text_bytes' => [1.kilobyte, 10.megabytes]
    }.freeze

    class InvalidError < StandardError; end

    class << self
      def settings_for(account_id)
        values = stored(account_id).slice(*DEFAULTS.keys)
        DEFAULTS.merge(values.to_h { |key, value| [key, value.to_i.positive? ? value.to_i : DEFAULTS[key]] })
      end

      def payload(account_id)
        { local_upload: settings_for(account_id), limits: LIMITS }
      end

      def update!(account_id, params)
        input = (params.respond_to?(:to_unsafe_h) ? params.to_unsafe_h : params.to_h).stringify_keys.slice(*DEFAULTS.keys)
        raise InvalidError, 'No local upload settings supplied.' if input.empty?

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
        input.each_with_object({}) do |(key, value), settings|
          min, max = LIMITS[key]
          next unless min

          parsed = value.to_s.strip.match?(/\A\d+\z/) ? value.to_i : -1
          unless parsed.between?(min, max)
            raise InvalidError, "#{key} must be between #{min} and #{max} bytes."
          end

          settings[key] = parsed
        end
      end
    end
  end
end
