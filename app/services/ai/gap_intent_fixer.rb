# Fixes a knowledge gap by adding keywords to a keyword rule: either an existing rule or a new one.
# A fixed reply is optional; without one the rule only guides the AI. Approving an AI suggestion may charge credits.
module Ai
  class GapIntentFixer
    class Error < StandardError; end

    def initialize(query, user:, keywords:, **options)
      @query = query
      @user = user
      @account_id = query.account_id
      @keywords = normalize_keywords(keywords)
      @rule_id = options[:rule_id].presence
      @reply = options[:reply].to_s.strip
      @description = options[:description].to_s.strip
      @name = sanitize_name(options[:name])
      @auto = options[:auto] == true
    end

    def call
      validate!
      Ai::GapApprovalCharge.charge!(@query) if @query.fix_status == 'ready'
      rule = nil
      ActiveRecord::Base.transaction do
        rule = @rule_id ? append_keywords! : create_rule!
        attrs = { fix_status: 'approved', fix_approved_at: Time.current, fix_approved_by_id: @user&.id,
                  ai_analysis: @query.ai_analysis.to_h.merge(
                    'approved_keywords' => @keywords, 'approved_keyword' => @keywords.first, 'approved_rule' => rule.name
                  ) }
        attrs[:fix_auto_approved] = true if @auto
        @query.update!(attrs)
        mark_covered_gaps!(rule)
      end
      Ai::GapFixIndexJob.perform_later(@query.id, index_faq: false, intent_rule: true)
      @query
    rescue Ai::GapApprovalCharge::Error => e
      raise Error, e.message
    end

    private

    def normalize_keywords(values)
      Array(values).flat_map { |value| value.to_s.split("\n") }
                   .map { |value| value.strip.downcase }.compact_blank.uniq
    end

    def validate!
      raise Error, 'Knowledge gap fixing is disabled for this account.' unless Ai::GapFeature.fix_enabled?(@account_id)
      raise Error, 'This gap is already fixed.' if %w[queued analyzing approved].include?(@query.fix_status)

      validate_keywords!
      validate_content_missing!
    end

    def validate_keywords!
      raise Error, 'At least one keyword is required.' if @keywords.empty?
      raise Error, "At most #{AiToolsAiIntentRule::MAX_KEYWORDS} keywords are allowed." if @keywords.size > AiToolsAiIntentRule::MAX_KEYWORDS

      max_length = AiToolsAiIntentRule::MAX_KEYWORD_LENGTH
      return unless @keywords.any? { |keyword| keyword.length > max_length }

      raise Error, "Each keyword must be at most #{max_length} characters."
    end

    def validate_content_missing!
      analysis = @query.ai_analysis.to_h
      return unless analysis['verdict'] == 'content_missing' && fixed_reply.blank?

      raise Error, 'This gap has no answer in the indexed content. Add an FAQ or provide a fixed reply before saving a keyword rule.'
    end

    def fixed_reply
      return @reply if @reply.present?

      AiToolsAiIntentRule.find_by(account_id: @account_id, id: @rule_id)&.reply
    end

    def append_keywords!
      rule = AiToolsAiIntentRule.find_by(account_id: @account_id, id: @rule_id)
      raise Error, 'Keyword rule not found.' unless rule

      rule.update!(keywords: rule.keywords + @keywords, reply: @reply.presence || rule.reply)
      rule
    rescue ActiveRecord::RecordInvalid => e
      raise Error, e.record.errors.full_messages.to_sentence
    end

    def create_rule!
      matcher = Ai::GapKeywordRuleMatcher.new(@account_id)
      draft = { 'name' => @name, 'description' => @description, 'keywords' => @keywords, 'reply' => @reply }
      similar = matcher.find(draft)
      return matcher.merge!(similar, draft) if similar

      AiTools::Limits.check!(@account_id, 'keyword_rules')
      AiToolsAiIntentRule.create!(account_id: @account_id, name: unique_name, reply: @reply, keywords: @keywords,
                              description: @description.presence || "Created from a knowledge gap: #{@query.question}".first(500))
    rescue AiTools::Limits::LimitError => e
      raise Error, e.message
    rescue ActiveRecord::RecordInvalid => e
      raise Error, e.record.errors.full_messages.to_sentence
    end

    def mark_covered_gaps!(rule)
      AiToolsAiUnansweredQuery.where(account_id: @account_id, status: 'open')
                          .where.not(id: @query.id)
                          .where(fix_status: [nil, 'ready', 'queued'])
                          .find_each do |gap|
        hits = Ai::GapRuleCoverage.matching_keywords(rule, gap.question)
        next if hits.empty?

        Ai::GapRuleCoverage.mark_covered!(gap, rule, hits, covered_by_gap_id: @query.id, auto: @auto)
      end
    end

    def sanitize_name(value)
      value.to_s.strip.downcase.gsub(/[^a-z0-9_]+/, '_').gsub(/\A_+|_+\z/, '').first(100)
    end

    def unique_name
      base = @name.presence || @keywords.first.to_s.gsub(/[^a-z]+/, '_').gsub(/\A_+|_+\z/, '').first(40).presence || 'rule'
      name = base
      name = "#{base}_#{('a'..'z').to_a.sample(4).join}" while name_taken?(name)
      name
    end

    def name_taken?(name)
      AiToolsAiIntentRule.exists?(account_id: @account_id, name: name) ||
        AiToolsHubConfig.exists?(account_id: @account_id, config_type: 'intent', name: name)
    end
  end
end
