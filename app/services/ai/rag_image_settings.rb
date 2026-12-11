# Superadmin-only RAG image understanding settings, stored under the account's `rag_engine`
# hub configuration. The account dashboard cannot change these values; the RAG indexer reads
# them via `.settings_for(account_id)` while re-indexing.
#
# The vision model itself is owned by the `vision` role in Ai::ModelProviders; this service
# only controls how images are read.
module Ai
  class RagImageSettings
    NAME = 'image'.freeze
    DEFAULT_MODEL = 'deepseek/deepseek-v4.1-flash-1017'.freeze
    MODES = %w[off alt vision auto].freeze

    DEFAULT_PROMPT = 'Extract all visible text and describe tables, charts, diagrams, products, and other support-relevant image content.'.freeze

    DEFAULTS = {
      'enabled' => true,
      'mode' => 'vision',
      'include_alt_text' => true,
      'max_images_per_page' => 5,
      'max_image_bytes' => 5_242_880,
      'min_image_bytes' => 2_048,
      'prompt' => DEFAULT_PROMPT
    }.freeze

    class InvalidError < StandardError; end

    class << self
      # Effective settings (defaults overlaid with whatever is stored).
      def settings_for(account_id)
        DEFAULTS.merge(normalized(stored(account_id)))
      end

      # Serializer-friendly payload for the superadmin UI.
      def payload(account_id)
        { image: settings_for(account_id), modes: MODES, default_model: DEFAULT_MODEL }
      end

      def enabled?(account_id)
        settings_for(account_id)['enabled']
      end

      # Model used for vision calls: the AI model providers `vision` role, then any legacy
      # value from the old `rag_engine.image.model`, then the budget default.
      def model_for(account_id)
        role_model = Ai::ModelProviders.roles(account_id)['vision'].to_h['model'].to_s.strip
        return role_model if role_model.present?

        stored(account_id)['model'].to_s.strip.presence || DEFAULT_MODEL
      end

      def update!(account_id, params)
        backfill!(account_id)
        input = (params.respond_to?(:to_unsafe_h) ? params.to_unsafe_h : params.to_h).stringify_keys.slice(*DEFAULTS.keys)
        raise InvalidError, 'No image settings supplied.' if input.empty?

        settings = settings_for(account_id).merge(validate!(input))
        write!(account_id, settings)
        payload(account_id)
      end

      # One-time cleanup for values written before the vision model moved to Ai::ModelProviders:
      # OCR mode becomes vision, OCR settings and the duplicated model are removed, and any
      # legacy model is copied to the vision role when it has none.
      def backfill!(account_id)
        row = engine_row(account_id)
        return unless row

        current = (row.value.presence || row.default_value).to_h
        image = current[NAME].to_h.dup
        return if image.empty?

        legacy_model = image.delete('model').to_s.strip
        image.delete('ocr_fallback')
        image['mode'] = 'vision' if image['mode'].to_s == 'ocr'
        value = current.dup
        value[NAME] = image.slice(*DEFAULTS.keys)
        row.update!(value: value) if value != current

        return if legacy_model.blank?
        return if Ai::ModelProviders.roles(account_id).dig('vision', 'model').to_s.present?

        Ai::ModelProviders.update!(account_id, roles: { 'vision' => { 'model' => legacy_model } })
      end

      private

      def engine_row(account_id)
        N8nHubConfig.find_by(account_id: account_id, config_type: 'rag_engine', is_active: true)
      end

      def stored(account_id)
        row = engine_row(account_id)
        return {} unless row

        (row.value.presence || row.default_value).to_h[NAME].to_h
      end

      def normalized(image)
        value = image.to_h.dup
        value.delete('model')
        value.delete('ocr_fallback')
        value['mode'] = 'vision' if value['mode'].to_s == 'ocr'
        value.slice(*DEFAULTS.keys)
      end

      def write!(account_id, settings)
        row = engine_row(account_id)
        raise InvalidError, 'This account has no RAG engine configuration yet.' unless row

        value = (row.value.presence || row.default_value).to_h.dup
        value[NAME] = settings
        row.update!(value: value)
      end

      def validate!(input)
        settings = {}
        settings['enabled'] = bool(input['enabled']) if input.key?('enabled')

        if input.key?('mode')
          mode = input['mode'].to_s.strip.downcase
          raise InvalidError, "Unknown image mode: #{mode}" unless MODES.include?(mode)

          settings['mode'] = mode
        end

        settings['include_alt_text'] = bool(input['include_alt_text']) if input.key?('include_alt_text')

        if input.key?('max_images_per_page')
          settings['max_images_per_page'] = int(input['max_images_per_page'], 1, 50, 'max_images_per_page')
        end
        if input.key?('max_image_bytes')
          settings['max_image_bytes'] = int(input['max_image_bytes'], 1, 20_971_520, 'max_image_bytes')
        end
        if input.key?('min_image_bytes')
          settings['min_image_bytes'] = int(input['min_image_bytes'], 0, 1_048_576, 'min_image_bytes')
        end

        if input.key?('prompt')
          prompt = input['prompt'].to_s.strip
          raise InvalidError, 'Vision prompt cannot be blank.' if prompt.empty?
          raise InvalidError, 'Vision prompt is too long (maximum 2000 characters).' if prompt.length > 2000

          settings['prompt'] = prompt
        end

        settings
      end

      def bool(value)
        ActiveModel::Type::Boolean.new.cast(value) == true
      end

      def int(value, min, max, key)
        parsed = value.to_s.strip.match?(/\A\d+\z/) ? value.to_i : -1
        raise InvalidError, "#{key} must be a whole number from #{min} to #{max}." unless parsed.between?(min, max)

        parsed
      end
    end
  end
end
