# Creates an API spoke from an approved knowledge gap spoke draft.
# Approving an AI suggestion may charge credits via the gap approve setting.
module Ai
  class GapSpokeWriter
    class Error < StandardError; end

    NAME_MAX = 100
    DESCRIPTION_MAX = 2000
    INSTRUCTION_MAX = 3000
    URL_MAX = 2000

    def initialize(query, user:, draft:)
      @query = query
      @user = user
      @account_id = query.account_id
      base = query.ai_analysis.to_h['spoke_draft'].to_h
      given = draft.to_h.stringify_keys.compact_blank
      @draft = base.merge(given.slice('name', 'description', 'url', 'ai_intent_instruction', 'ai_output_instruction'))
    end

    def call
      validate!
      Ai::GapApprovalCharge.charge!(@query)
      spoke = nil
      ActiveRecord::Base.transaction do
        spoke = create_spoke!
        @query.update!(fix_status: 'approved', fix_approved_at: Time.current, fix_approved_by_id: @user&.id,
                       ai_analysis: @query.ai_analysis.to_h.merge('approved_spoke' => spoke.name))
      end
      @query
    rescue Ai::GapApprovalCharge::Error => e
      raise Error, e.message
    end

    private

    def validate!
      raise Error, 'Knowledge gap fixing is disabled for this account.' unless Ai::GapFeature.fix_enabled?(@account_id)
      raise Error, 'Only suggested fixes that are ready can be approved.' unless @query.fix_status == 'ready'
      raise Error, 'This gap has no spoke draft.' if @query.ai_analysis.to_h['spoke_draft'].blank?
      raise Error, 'The spoke name is required.' if name.blank?
      raise Error, 'The URL must start with http:// or https://.' unless url.match?(%r{\Ahttps?://}i) && url.length <= URL_MAX
      raise Error, 'The output instruction is required.' if @draft['ai_output_instruction'].to_s.strip.blank?

      AiTools::Limits.check!(@account_id, 'spokes')
    rescue AiTools::Limits::LimitError => e
      raise Error, e.message
    end

    def name
      @name ||= @draft['name'].to_s.strip.downcase.gsub(/[^a-z0-9_]+/, '_').gsub(/\A_+|_+\z/, '').first(NAME_MAX - 5)
    end

    def url
      @draft['url'].to_s.strip
    end

    def unique_name
      return name unless AiToolsSpokeConfig.exists?(account_id: @account_id, name: name)

      "#{name}_#{SecureRandom.hex(2)}"
    end

    def create_spoke!
      intent = (@draft['ai_intent_instruction'].presence || @draft['description']).to_s.strip.first(DESCRIPTION_MAX)
      AiToolsSpokeConfig.create!(
        account_id: @account_id, name: unique_name, source: 'manual', is_active: true, parameters: {},
        description: @draft['description'].to_s.strip.first(DESCRIPTION_MAX),
        ai_intent_instruction: intent,
        api_template: AiTools::SpokeTemplate.build(method: 'GET', url: url, headers: { 'Accept' => 'application/json' }),
        ai_output_instruction: @draft['ai_output_instruction'].to_s.strip.first(INSTRUCTION_MAX)
      )
    rescue ActiveRecord::RecordInvalid => e
      raise Error, e.record.errors.full_messages.to_sentence
    end
  end
end
