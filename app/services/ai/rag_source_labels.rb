module Ai
  # Converts stored RAG chunk source keys (URLs, file://uuid#page=N) into
  # human-readable labels: "Source name (Source type)".
  class RagSourceLabels
    TYPE_LABELS = {
      'website' => 'Website',
      'url' => 'Cloud document / URL',
      'file' => 'Local text file'
    }.freeze

    def initialize(account_id)
      @account_id = account_id
    end

    def labels_for(sources)
      entries = load_entries
      Array(sources).compact.map(&:to_s).uniq.map do |source|
        label_for(source, entries)
      end.uniq
    end

    private

    def load_entries
      entries = AiToolsRagSource.where(account_id: @account_id).filter_map do |row|
        config = row.value.presence || row.default_value || {}
        base_key = config['source_key'].presence || config['url'].presence || "file://#{row.id}"
        {
          name: row.name,
          type: config['source_type'].presence || 'website',
          base_key: base_key.to_s
        }
      end
      entries.sort_by { |entry| -entry[:base_key].length }
    end

    def label_for(source, entries)
      entry = entries.find { |item| source_matches?(item[:base_key], source) }
      return "#{entry[:name]} (#{type_label(entry[:type])})" if entry

      fallback_label(source)
    end

    def source_matches?(base_key, source)
      return false if base_key.blank?

      normalized = base_key.chomp('/')
      source == base_key ||
        source.start_with?("#{base_key}#") ||
        source.start_with?("#{normalized}/") ||
        source.start_with?("#{normalized}?")
    end

    def type_label(type)
      TYPE_LABELS[type] || type.to_s.humanize
    end

    def fallback_label(source)
      return 'Local text file' if source.start_with?('file://')
      return 'Website' if source.match?(%r{\Ahttps?://})

      source
    end
  end
end
