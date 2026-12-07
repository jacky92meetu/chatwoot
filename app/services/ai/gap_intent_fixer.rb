# Fixes a knowledge gap by adding a keyword to a keyword rule: either an existing rule or a new one with a fixed reply.
# Saving is free; no credits are charged.
module Ai
  class GapIntentFixer
    class Error < StandardError; end

    def initialize(query, user:, keyword:, rule_id: nil, reply: nil)
      @query = query
      @user = user
      @account_id = query.account_id
      @keyword = keyword.to_s.strip.downcase
      @rule_id = rule_id.presence
      @reply = reply.to_s.strip
    end

    def call
      validate!
      rule = nil
      ActiveRecord::Base.transaction do
        rule = @rule_id ? append_keyword! : create_rule!
        @query.update!(fix_status: 'approved', fix_approved_at: Time.current, fix_approved_by_id: @user&.id,
                       ai_analysis: @query.ai_analysis.to_h.merge('approved_keyword' => @keyword, 'approved_rule' => rule.name))
      end
      @query
    end

    private

    def validate!
      raise Error, 'Knowledge gap fixing is disabled for this account.' unless Ai::GapFeature.fix_enabled?(@account_id)
      raise Error, 'This gap is already fixed.' if %w[queued analyzing approved].include?(@query.fix_status)
      raise Error, 'The keyword is required.' if @keyword.blank?
      raise Error, "The keyword must be at most #{N8nAiIntentRule::MAX_KEYWORD_LENGTH} characters." if @keyword.length > N8nAiIntentRule::MAX_KEYWORD_LENGTH
      raise Error, 'Enter the reply for the new keyword rule.' if @rule_id.nil? && @reply.blank?
    end

    def append_keyword!
      rule = N8nAiIntentRule.find_by(account_id: @account_id, id: @rule_id)
      raise Error, 'Keyword rule not found.' unless rule

      rule.update!(keywords: rule.keywords + [@keyword])
      rule
    rescue ActiveRecord::RecordInvalid => e
      raise Error, e.record.errors.full_messages.to_sentence
    end

    def create_rule!
      N8nAiIntentRule.create!(account_id: @account_id, name: unique_name, reply: @reply, keywords: [@keyword],
                              description: "Created from a knowledge gap: #{@query.question}".first(500))
    rescue ActiveRecord::RecordInvalid => e
      raise Error, e.record.errors.full_messages.to_sentence
    end

    def unique_name
      base = @keyword.gsub(/[^a-z]+/, '_').gsub(/\A_+|_+\z/, '').first(40).presence || 'rule'
      name = base
      name = "#{base}_#{('a'..'z').to_a.sample(4).join}" while N8nAiIntentRule.exists?(account_id: @account_id, name: name)
      name
    end
  end
end
