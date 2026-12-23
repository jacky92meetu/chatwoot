# Finds an existing keyword rule similar to a knowledge-gap keyword-rule draft so the draft can
# extend that rule instead of creating a near duplicate. Uses deterministic token matching, or
# an LLM comparison when the super-admin setting `llmKeywordRuleSimilarity` is enabled.
module Ai
  class GapKeywordRuleMatcher
    NAME_JACCARD = 0.4
    DESCRIPTION_JACCARD = 0.5
    MAX_RULES = 40
    GENERIC_TOKENS = %w[rule rules keyword keywords intent intents use using when the a an this that customer customers ask asks about for and or how to make their with in of on by from ai].freeze

    def initialize(account_id)
      @account_id = account_id
    end

    # draft: hash with 'name', 'description', 'keywords' (and optional 'reply').
    def find(draft)
      draft = (draft || {}).to_h
      return nil if draft.blank?

      deterministic = deterministic_match(draft)
      return deterministic if deterministic

      if Ai::GapSettings.for(@account_id)['llmKeywordRuleSimilarity'] == true
        found, resolved = llm_match(draft)
        return found if resolved
      end
      nil
    end

    def merge!(rule, draft)
      draft = (draft || {}).to_h
      keywords = (Array(rule.keywords) + Array(draft['keywords'])).map { |value| value.to_s.strip.downcase }
                                                                    .compact_blank.uniq.first(AiToolsAiIntentRule::MAX_KEYWORDS)
      rule.update!(keywords: keywords, description: merged_description(rule.description, draft['description']), reply: '')
      rule
    end

    private

    def deterministic_match(draft)
      draft_keywords = normalize_keywords(draft['keywords'])
      draft_name = tokens(draft['name'])
      draft_description = tokens(draft['description'])
      best = nil
      best_score = 0.0

      rules.each do |rule|
        score = similarity_score(rule, draft_keywords, draft_name, draft_description)
        next if score <= 0 || score <= best_score

        best = rule
        best_score = score
      end
      best
    end

    def similarity_score(rule, draft_keywords, draft_name, draft_description)
      return 10.0 if (normalize_keywords(rule.keywords) & draft_keywords).any?

      name_score = jaccard(tokens(rule.name), draft_name)
      description_score = jaccard(tokens(rule.description), draft_description)
      return name_score if name_score >= NAME_JACCARD
      return description_score if description_score >= DESCRIPTION_JACCARD

      0.0
    end

    def llm_match(draft)
      rules_list = rules
      return [nil, false] if rules_list.empty?

      Ai::ActionCharges.ensure_credits!(@account_id)
      cfg = Ai::HubConfig.load(@account_id)
      model = Ai::GapSettings.for(@account_id)['model'].presence || cfg[:ai_tools_rag].to_h['chatModel']
      return [nil, false] if model.blank?

      data = Ai::LlmClients.for(cfg, 'gap', account_id: @account_id).chat(
        { model: model, temperature: 0, max_tokens: 100, reasoning: { enabled: false },
          messages: [{ role: 'system', content: SYSTEM_PROMPT }, { role: 'user', content: llm_prompt(draft, rules_list) }] }
      )
      parsed = parse_json(data.dig('choices', 0, 'message', 'content').to_s)
      return [nil, false] unless parsed.is_a?(Hash)

      id = parsed['rule_id'].to_i
      [rules_list.find { |rule| rule.id == id }, true]
    rescue Ai::ActionCharges::InsufficientCreditsError
      raise
    rescue StandardError => e
      Rails.logger.warn("[Ai::GapKeywordRuleMatcher] LLM similarity failed: #{e.class}: #{e.message}")
      [nil, false]
    end

    SYSTEM_PROMPT = <<~PROMPT.freeze
      You compare a new keyword-rule draft with existing keyword rules and decide whether the draft describes the SAME topic.
      Only pick a rule when it is about the same subject (for example both about the same product or planning rule), not just any rule.
      Reply with one JSON object and nothing else: {"rule_id": <existing rule id or null>}.
    PROMPT

    def llm_prompt(draft, rules_list)
      existing = rules_list.map do |rule|
        "id=#{rule.id} name=#{rule.name} description=#{rule.description.to_s.first(300)} keywords=#{Array(rule.keywords).first(30).join(', ')}"
      end.join("\n")
      <<~TEXT
        DRAFT:
        name=#{draft['name']}
        description=#{draft['description'].to_s.first(500)}
        keywords=#{Array(draft['keywords']).first(30).join(', ')}

        EXISTING RULES:
        #{existing}

        Which existing rule id, if any, has the same topic as the draft?
      TEXT
    end

    def rules
      @rules ||= AiToolsAiIntentRule.where(account_id: @account_id).order(:id).limit(MAX_RULES).to_a
    end

    def normalize_keywords(values)
      list = values.is_a?(Array) ? values : values.to_s.split(/[\n,]/)
      list.map { |value| value.to_s.strip.downcase }.compact_blank.uniq
    end

    def tokens(value)
      value.to_s.downcase.scan(/[a-z0-9:]+/).reject { |token| token.length < 2 || GENERIC_TOKENS.include?(token) }.uniq
    end

    def jaccard(left, right)
      return 0.0 if left.empty? || right.empty?

      shared = (left & right).size.to_f
      union = (left | right).size
      union.zero? ? 0.0 : shared / union
    end

    def merged_description(existing, incoming)
      existing = existing.to_s.strip
      incoming = incoming.to_s.strip
      return existing if incoming.blank?
      return incoming.first(500) if existing.blank?
      return existing if existing.downcase.include?(incoming.downcase)
      return incoming.first(500) if incoming.downcase.include?(existing.downcase)

      "#{existing} #{incoming}".first(500)
    end

    def parse_json(text)
      cleaned = text.to_s.gsub(%r{<think>[\s\S]*?</think>}i, '').strip.sub(/\A```(?:json)?\s*/i, '').sub(/```\s*\z/, '')
      first = cleaned.index('{')
      last = cleaned.rindex('}')
      return nil unless first && last && last > first

      JSON.parse(cleaned[first..last])
    end
  end
end
