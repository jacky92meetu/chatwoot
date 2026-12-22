# Cancels an approved knowledge gap fix: removes what the approval created (FAQ entry, URL source, spoke or keyword)
# and puts the gap back to its pre-approval state. Sources that existed before the fix are left untouched.
module Ai
  class GapFixReverter
    class Error < StandardError; end

    APPROVED_KEYS = %w[approved_question approved_answer approved_url approved_source_id approved_source_created
                       approved_spoke approved_keywords approved_keyword approved_rule approved_entry_id verification].freeze

    def initialize(query)
      @query = query
      @account_id = query.account_id
      @analysis = query.ai_analysis.to_h
    end

    def call
      raise Error, 'Only approved fixes can be reverted.' unless @query.fix_status == 'approved'

      ActiveRecord::Base.transaction do
        undo!
        reopen!
      end
      Ai::GapRevertIndexJob.perform_later(@account_id) if @reindex
      @query
    end

    private

    def undo!
      if @analysis['approved_spoke'].present?
        AiToolsSpokeConfig.where(account_id: @account_id, name: @analysis['approved_spoke']).destroy_all
      elsif @analysis['approved_keywords'].present? || @analysis['approved_keyword'].present?
        remove_keyword
      elsif @analysis['approved_url'].present?
        remove_url_source
      elsif @analysis['approved_entry_id'].present?
        remove_entry
      elsif @analysis['approved_answer'].present?
        remove_faq_entry
      end
    end

    def remove_keyword
      rule = AiToolsAiIntentRule.find_by(account_id: @account_id, name: @analysis['approved_rule'])
      return unless rule

      removed = Array(@analysis['approved_keywords'].presence || @analysis['approved_keyword']).map(&:to_s)
      keywords = rule.keywords - removed
      keywords.empty? ? rule.destroy! : rule.update!(keywords: keywords)
    end

    def remove_url_source
      created_sources.each do |source|
        key = (source.value.presence || source.default_value).to_h['source_key']
        source.destroy!
        Ai::RagIndexer.cleanup_file(@account_id, key)
      end
    end

    # Fixes approved before the source was recorded are matched by the "Gap fix:" name the writer gives new URL sources.
    def created_sources
      scope = AiToolsRagSource.where(account_id: @account_id)
      return scope.where(id: @analysis['approved_source_id']).to_a if @analysis['approved_source_created']
      return [] if @analysis.key?('approved_source_created')

      url = @analysis['approved_url'].to_s.chomp('/')
      scope.where('name LIKE ?', 'Gap fix: %').select { |row| (row.value.presence || row.default_value).to_h['url'].to_s.chomp('/') == url }
    end

    def remove_entry
      entry = AiToolsAiGapFaqEntry.find_by(id: @analysis['approved_entry_id'], account_id: @account_id)
      source = AiToolsRagSource.find_by(account_id: @account_id, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME)
      return unless entry

      key = Ai::GapFaqWriter.entry_key(source, entry) if source
      entry.destroy!
      Ai::RagIndexer.cleanup_file(@account_id, key)
    end

    def remove_faq_entry
      source = AiToolsRagSource.find_by(account_id: @account_id, name: Ai::GapFaqWriter::SOURCE_NAME)
      file = source&.rag_file
      return unless file

      entry = "## #{@analysis['approved_question']}\n#{@analysis['approved_answer']}"
      raise Error, 'The saved FAQ entry was edited or removed, so it cannot be reverted automatically.' unless file.content.to_s.include?(entry)

      content = file.content.sub(entry, '').gsub(/\n{3,}/, "\n\n").strip
      @reindex = true
      return drop_empty_faq(source, file) if content.blank?

      file.update!(content: content, byte_size: content.bytesize)
    end

    def drop_empty_faq(source, file)
      key = (source.value.presence || source.default_value).to_h['source_key']
      file.destroy!
      Ai::RagIndexer.cleanup_file(@account_id, key)
      @reindex = false
    end

    def reopen!
      reopen_resolved_rows if @query.fix_approved_at
      @query.reload.update!(fix_status: @analysis['verdict'].present? ? 'ready' : nil, fix_approved_at: nil, fix_approved_by_id: nil,
                            ai_analysis: @analysis.except(*APPROVED_KEYS))
    end

    # Reopens this gap and its twins that the fix resolved after it was approved.
    def reopen_resolved_rows
      AiToolsAiUnansweredQuery.where(account_id: @account_id, question_normalized: @query.question_normalized, status: 'resolved')
                          .where(resolved_at: @query.fix_approved_at..)
                          .find_each { |row| row.update!(status: 'open', resolved_at: nil, resolved_by_id: nil) }
    end
  end
end
