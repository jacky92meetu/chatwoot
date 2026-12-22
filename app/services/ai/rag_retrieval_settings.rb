# Per-account RAG retrieval settings stored in the `rag_engine` hub config:
# confidence gating, optional reranking, query expansion and chunking controls.
module Ai
  class RagRetrievalSettings
    KEYS = %w[rerankEnabled rerankCandidates minScore minMargin queryExpansionEnabled chunkSize chunkOverlap].freeze
    DEFAULTS = {
      'rerankEnabled' => false,
      'rerankCandidates' => 10,
      'minScore' => 0.6,
      'minMargin' => 0.02,
      'queryExpansionEnabled' => false,
      'chunkSize' => 1200,
      'chunkOverlap' => 200
    }.freeze

    class InvalidError < StandardError; end

    class << self
      def for(account_id)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'rag_engine', is_active: true)
        resolve(row ? (row.value.presence || row.default_value).to_h : {})
      end

      # Resolve values from a rag_engine config hash (supports string or symbol keys).
      def resolve(values)
        raw = values.to_h
        chunk_size = int(raw['chunkSize'], DEFAULTS['chunkSize'])
        chunk_size = DEFAULTS['chunkSize'] unless chunk_size.between?(200, 5000)
        overlap = int(raw['chunkOverlap'], DEFAULTS['chunkOverlap'])
        overlap = DEFAULTS['chunkOverlap'] unless overlap.between?(0, chunk_size / 2)
        {
          'rerankEnabled' => bool(raw['rerankEnabled'], DEFAULTS['rerankEnabled']),
          'rerankCandidates' => int(raw['rerankCandidates'], DEFAULTS['rerankCandidates']).clamp(2, 30),
          'minScore' => float(raw['minScore'], DEFAULTS['minScore']).clamp(0.0, 1.0),
          'minMargin' => float(raw['minMargin'], DEFAULTS['minMargin']).clamp(0.0, 1.0),
          'queryExpansionEnabled' => bool(raw['queryExpansionEnabled'], DEFAULTS['queryExpansionEnabled']),
          'chunkSize' => chunk_size,
          'chunkOverlap' => overlap
        }
      end

      # Validate provided keys and return a merged rag_engine hash for saving.
      def apply(value, input)
        changes = input.to_h.stringify_keys.slice(*KEYS)
        return value.to_h if changes.empty?

        merged = value.to_h.merge(changes)
        current = resolve(value)
        candidate = resolve(merged)
        validate_changes!(changes, candidate)
        value.to_h.merge(candidate.slice(*KEYS))
      end

      def update!(account_id, attrs)
        row = AiToolsHubConfig.find_by(account_id: account_id, config_type: 'rag_engine', is_active: true)
        raise InvalidError, 'This account has no RAG engine configuration yet' unless row

        value = (row.value.presence || row.default_value).to_h
        normalized = apply(value, attrs)
        row.update!(value: normalized)
        resolve(normalized)
      end

      private

      def validate_changes!(changes, resolved)
        if changes.key?('chunkSize') && !changes['chunkSize'].to_s.match?(/\A\d+\z/)
          raise InvalidError, 'chunkSize must be a whole number from 200 to 5000'
        end
        if changes.key?('chunkOverlap') && !changes['chunkOverlap'].to_s.match?(/\A\d+\z/)
          raise InvalidError, 'chunkOverlap must be a whole number'
        end
        if changes.key?('chunkSize') && !changes['chunkSize'].to_i.between?(200, 5000)
          raise InvalidError, 'chunkSize must be a whole number from 200 to 5000'
        end
        if changes.key?('chunkOverlap') && !changes['chunkOverlap'].to_i.between?(0, resolved['chunkSize'] / 2)
          raise InvalidError, 'chunkOverlap must be between 0 and half of chunkSize'
        end
        if changes.key?('rerankCandidates') &&
           (!changes['rerankCandidates'].to_s.match?(/\A\d+\z/) || !changes['rerankCandidates'].to_i.between?(2, 30))
          raise InvalidError, 'rerankCandidates must be a whole number from 2 to 30'
        end
        return unless changes.key?('minScore') || changes.key?('minMargin')

        %w[minScore minMargin].each do |key|
          next unless changes.key?(key)
          next if changes[key].to_s.match?(/\A\d+(\.\d+)?\z/) && changes[key].to_f.between?(0, 1)

          raise InvalidError, "#{key} must be a number from 0 to 1"
        end
      end

      def bool(value, default)
        return default if value.nil? || value == ''

        ActiveModel::Type::Boolean.new.cast(value) == true
      end

      def int(value, default)
        return default.to_i if value.nil? || value.to_s.strip.empty?

        value.to_i
      end

      def float(value, default)
        return default.to_f if value.nil? || value.to_s.strip.empty?

        value.to_f
      end
    end
  end
end
