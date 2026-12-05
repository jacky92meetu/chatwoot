# Saves an approved knowledge gap fix into the account's "Approved Knowledge Gap FAQ" RAG source.
#
# The source is a file-type source, so website re-indexes keep it (the swap only deletes chunks of
# non-file sources) and the FAQ text stays in the database as the source of truth.
# Credits are charged here, and only here, using the configured `approveChargeCredits`.
module Ai
  class GapFaqWriter
    class Error < StandardError; end

    SOURCE_NAME = 'Approved Knowledge Gap FAQ'.freeze
    FILENAME = 'knowledge-gap-faq.md'.freeze
    QUESTION_MAX = 500
    ANSWER_MAX = 4000

    def initialize(query, user:, question: nil, answer: nil)
      @query = query
      @user = user
      @account_id = query.account_id
      analysis = query.ai_analysis.to_h
      @question = (question.presence || analysis['faq_question'].presence || query.question).to_s.squish.first(QUESTION_MAX)
      @answer = (answer.presence || analysis['faq_answer']).to_s.strip
    end

    def call
      validate!
      charged = charge!
      begin
        persist!(charged)
      rescue StandardError
        refund!(charged)
        raise
      end
      Ai::GapFixIndexJob.perform_later(@query.id)
      @query
    end

    private

    def validate!
      raise Error, 'Only suggested fixes that are ready can be approved.' unless @query.fix_status == 'ready'
      raise Error, 'The answer is empty. Write the answer before approving.' if @answer.blank?
      raise Error, "The answer must be #{ANSWER_MAX} characters or fewer." if @answer.length > ANSWER_MAX
    end

    def charge!
      amount = GapSettings.charge_credits(GapSettings.for(@account_id))
      return 0 if amount.zero? || !N8n::AiQuota.active?(@account_id)

      result = N8n::AiQuota.consume!(@account_id, reference: { type: 'N8nAiUnansweredQuery', id: @query.id },
                                                  amount: amount, reason: 'knowledge_gap_fix')
      raise Error, "Not enough AI credits to approve this fix (#{amount} required)." unless result[:ok]

      amount
    end

    def refund!(amount)
      return unless amount.positive? && N8n::AiQuota.mode_for(@account_id) == N8n::AiQuota::MODE_CREDIT

      N8n::AiQuota.adjust_credits!(@account_id, delta: amount, actor_id: @user&.id, reason: 'manual_adjustment',
                                                note: "Refund: knowledge gap fix ##{@query.id} failed")
    rescue StandardError => e
      Rails.logger.error("[Ai::GapFaqWriter] refund failed gap=#{@query.id}: #{e.class}: #{e.message}")
    end

    def persist!(charged)
      ActiveRecord::Base.transaction do
        append_entry!(faq_source)
        @query.update!(fix_status: 'approved', fix_approved_at: Time.current, fix_approved_by_id: @user&.id,
                       fix_credits_charged: charged,
                       ai_analysis: @query.ai_analysis.to_h.merge('approved_question' => @question, 'approved_answer' => @answer))
      end
    end

    def faq_source
      source = N8nHubConfig.find_by(account_id: @account_id, config_type: 'rag_site', name: SOURCE_NAME)
      return source if source

      N8n::Limits.check!(@account_id, 'rag_sources')
      config = { 'type' => 'rag_site', 'source_type' => 'file', 'enabled' => true, 'exclude' => [], 'selector' => '',
                 'source_key' => "file://#{SecureRandom.uuid}" }
      N8nHubConfig.create!(account_id: @account_id, config_type: 'rag_site', name: SOURCE_NAME, default_value: config,
                           value: config, is_active: true)
    rescue N8n::Limits::LimitError => e
      raise Error, e.message
    end

    def append_entry!(source)
      file = source.rag_file || source.build_rag_file
      entry = "## #{@question}\n#{@answer}"
      content = [file.content.presence, entry].compact.join("\n\n")
      file.assign_attributes(account_id: @account_id, filename: FILENAME, content_type: 'text/markdown',
                             content: content, byte_size: content.bytesize)
      file.save!
    rescue ActiveRecord::RecordInvalid => e
      raise Error, e.record.errors.full_messages.to_sentence
    end
  end
end
