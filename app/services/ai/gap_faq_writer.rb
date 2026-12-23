# Saves an approved knowledge gap fix into the account's "Approved Knowledge Gap FAQ" RAG source.
#
# The source is a file-type source, so website re-indexes keep it (the swap only deletes chunks of
# non-file sources) and the FAQ text stays in the database as the source of truth.
# Approving an AI suggestion may charge credits via the gap approve setting.
# A pasted `url` is saved as a URL source instead and indexed on its own by Ai::GapUrlIndexJob (no full re-index).
# `manual: true` saves an admin-written answer for any open gap without needing an analysis.
module Ai
  class GapFaqWriter
    class Error < StandardError; end

    SOURCE_NAME = 'Approved Knowledge Gap FAQ'.freeze
    ENTRY_SOURCE_NAME = 'Knowledge Gap Answers'.freeze
    QUESTION_MAX = 500
    ANSWER_MAX = 4000
    URL_MAX = 2000

    def self.entry_key(source, entry)
      "#{source.config['source_key']}#page=#{entry.id}"
    end

    def initialize(query, user:, question: nil, answer: nil, manual: false, url: nil, auto: false)
      @manual = manual
      @auto = auto
      @url = url.to_s.strip
      @query = query
      @user = user
      @account_id = query.account_id
      analysis = query.ai_analysis.to_h
      @question = (question.presence || analysis['faq_question'].presence || query.question).to_s.squish.first(QUESTION_MAX)
      @answer = (answer.presence || analysis['faq_answer']).to_s.strip
    end

    def call
      validate!
      AiTools::RagReindexQuota.ensure_available!(
        @account_id, message: 'Not enough AI credits to index this fix. Please top up AI credits and try again.'
      )
      Ai::GapApprovalCharge.charge!(@query) unless @manual
      persist!
      @url.present? ? Ai::GapUrlIndexJob.perform_later(@query.id) : Ai::GapFixIndexJob.perform_later(@query.id)
      @query
    rescue Ai::GapApprovalCharge::Error, AiTools::Limits::LimitError => e
      raise Error, e.message
    end

    private

    def validate!
      raise Error, 'Knowledge gap fixing is disabled for this account.' unless Ai::GapFeature.fix_enabled?(@account_id)
      validate_status!
      raise Error, "The URL must be #{URL_MAX} characters or fewer." if @url.length > URL_MAX
      raise Error, 'This URL is a JSON API, not a web page. Use or enable an API tool (spoke) instead of adding it as a knowledge source.' if api_url?
      raise Error, 'The answer is empty. Write the answer or paste a URL before saving.' if @answer.blank? && @url.blank?
      raise Error, "The answer must be #{ANSWER_MAX} characters or fewer." if @answer.length > ANSWER_MAX
    end

    def validate_status!
      return if @manual && @query.status == 'open' && AiToolsAiUnansweredQuery::FIX_BUSY_STATUSES.exclude?(@query.fix_status)
      return if !@manual && @query.fix_status == 'ready'

      raise Error, @manual ? 'This gap cannot be fixed manually right now.' : 'Only suggested fixes that are ready can be approved.'
    end

    def api_url?
      return false if @url.blank?

      base = @url.split('?').first
      analysis = @query.ai_analysis.to_h
      return true if analysis['data_url_is_api'] && analysis['data_url'].to_s.split('?').first == base

      AiToolsSpokeConfig.where(account_id: @account_id).any? { |spoke| spoke.api_template.to_s.include?(base) }
    end

    def persist!
      ActiveRecord::Base.transaction do
        @source_created = false
        @source = @url.present? ? url_source : faq_source
        approved = { 'approved_question' => @question, 'approved_answer' => @answer }
        approved['approved_entry_id'] = create_entry!.id if @url.blank?
        approved.merge!('approved_url' => @url, 'approved_source_id' => @source.id, 'approved_source_created' => @source_created) if @url.present?
        @query.update!(fix_status: 'approved', fix_approved_at: Time.current, fix_approved_by_id: @user&.id, fix_auto_approved: @auto,
                       ai_analysis: @query.ai_analysis.to_h.merge(approved))
      end
    end

    # Reuses an existing source for the same URL, otherwise adds a single-page URL source.
    def url_source
      existing = AiToolsRagSource.where(account_id: @account_id).find do |row|
        config = row.config
        config['source_type'] == 'url' && config['url'].to_s.chomp('/') == @url.chomp('/')
      end
      return enable!(existing) if existing

      @source_created = true

      AiTools::Limits.check!(@account_id, 'rag_sources')
      config = { 'type' => 'rag_site', 'source_type' => 'url', 'enabled' => true, 'exclude' => [], 'selector' => '',
                 'url' => @url, 'source_key' => @url }
      AiToolsRagSource.create!(account_id: @account_id, name: url_source_name, default_value: config,
                           value: config, is_active: true)
    rescue AiTools::Limits::LimitError => e
      raise Error, e.message
    rescue ActiveRecord::RecordInvalid => e
      raise Error, e.record.errors.full_messages.to_sentence
    end

    def enable!(source)
      config = (source.value.presence || source.default_value).merge('enabled' => true)
      source.update!(value: config, is_active: true)
      source
    end

    def url_source_name
      uri = URI.parse(@url)
      "Gap fix: #{uri.host}#{uri.path}".first(90) + "-#{SecureRandom.hex(2)}"
    rescue URI::InvalidURIError
      raise Error, 'The URL is not valid.'
    end

    def faq_source
      source = AiToolsRagSource.find_by(account_id: @account_id, name: ENTRY_SOURCE_NAME)
      return source if source

      AiTools::Limits.check!(@account_id, 'rag_sources')
      config = { 'type' => 'rag_site', 'source_type' => 'file', 'enabled' => true, 'exclude' => [], 'selector' => '',
                 'source_key' => "file://#{SecureRandom.uuid}" }
      AiToolsRagSource.create!(account_id: @account_id, name: ENTRY_SOURCE_NAME, default_value: config,
                           value: config, is_active: true)
    rescue AiTools::Limits::LimitError => e
      raise Error, e.message
    end

    # Every approval is its own record, so many (auto) fixes never pile up in one shared file.
    def create_entry!
      normalized = AiToolsAiUnansweredQuery.normalize(@question).first(500)
      taken = AiToolsAiGapFaqEntry.exists?(account_id: @account_id, question_normalized: normalized)
      raise Error, 'A saved answer for this question already exists.' if taken

      AiToolsAiGapFaqEntry.create!(account_id: @account_id, query_id: @query.id, conversation_id: @query.conversation_id,
                               created_by_id: @user&.id, question: @question, answer: @answer, auto_approved: @auto, origin: entry_origin)
    rescue ActiveRecord::RecordInvalid => e
      raise Error, e.record.errors.full_messages.to_sentence
    end

    def entry_origin
      return 'manual' if @manual

      @query.ai_analysis.to_h['agent_evidence'] ? 'agent' : 'ai'
    end
  end
end
