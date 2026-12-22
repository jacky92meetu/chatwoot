# Lists existing knowledge-base content, spokes and keyword rules that already cover what a gap fix is about to save,
# so the admin can confirm before creating a duplicate. Read-only.
module Ai
  class GapDuplicateCheck
    # `fields` may hold :question, :url, :name, :keyword and :keywords; `kind` is faq, spoke or keyword.
    def initialize(query, kind:, **fields)
      @account_id = query.account_id
      @kind = kind.to_s
      @question = (fields[:question].presence || query.question).to_s.squish
      @url = fields[:url].to_s.strip
      @name = fields[:name].to_s.strip.downcase
      @description = fields[:description].to_s.strip
      @keywords = normalize_keywords(fields[:keywords], fields[:keyword])
    end

    def call
      found = []
      found.concat(rag_matches) if @kind == 'faq'
      found.concat(spoke_matches) if @kind == 'spoke'
      found.concat(keyword_matches)
      found
    end

    private

    def rag_matches
      found = []
      sources = AiToolsRagSource.where(account_id: @account_id).includes(:rag_file)
      sources.each do |source|
        config = source.value.presence || source.default_value
        found << match('rag', source.name, 'Same URL is already indexed.') if same_url?(config['url'])
        found << match('rag', source.name, 'The same question is already answered here.') if faq_entry?(source)
      end
      found
    end

    def same_url?(other)
      @url.present? && other.present? && other.to_s.chomp('/') == @url.chomp('/')
    end

    def faq_entry?(source)
      source.rag_file&.content.to_s.downcase.include?("## #{@question.downcase}\n")
    end

    def spoke_matches
      AiToolsSpokeConfig.where(account_id: @account_id).filter_map do |spoke|
        if spoke.name == @name
          match('spoke', spoke.name, 'A spoke with this name already exists.')
        elsif @url.present? && spoke.api_template.to_s.include?(@url)
          match('spoke', spoke.name, 'A spoke already calls this URL.')
        end
      end
    end

    def keyword_matches
      found = AiToolsAiIntentRule.where(account_id: @account_id).filter_map do |rule|
        hit = if @kind == 'keyword'
                @keywords.find { |keyword| rule.keywords.include?(keyword) }
              else
                rule.keywords.find { |word| matches_question?(word) }
              end
        match('keyword', rule.name, "Keyword \"#{hit}\" already matches.") if hit
      end
      if @kind == 'keyword' && found.empty?
        similar = Ai::GapKeywordRuleMatcher.new(@account_id).find('name' => @name, 'description' => @description,
                                                                  'keywords' => @keywords)
        found << match('keyword', similar.name, 'A similar keyword rule already exists.') if similar
      end
      found
    end

    def normalize_keywords(primary, legacy)
      Array(primary).concat(Array(legacy))
                    .flat_map { |value| value.to_s.split("\n") }
                    .map { |value| value.strip.downcase }.compact_blank.uniq
    end

    def matches_question?(word)
      return @question.downcase.include?(word) unless word.match?(/\A[a-z0-9 ]+\z/)

      @question.downcase.match?(/\b#{Regexp.escape(word)}\b/)
    end

    def match(kind, name, detail)
      { kind: kind, name: name, detail: detail }
    end
  end
end
