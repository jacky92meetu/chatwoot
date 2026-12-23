# Administers the entries stored in the auto-created "Knowledge Gap Answers" RAG source.
class Ai::GapFaqEntryManager
  class Error < StandardError; end

  def initialize(account:, user:)
    @account = account
    @account_id = account.id
    @user = user
  end

  def create(question:, answer:)
    attrs = validated_attributes(question, answer)
    ensure_unique!(attrs[:question_normalized])
    ensure_index_credits!
    entry = nil
    ActiveRecord::Base.transaction do
      ensure_source!
      entry = AiToolsAiGapFaqEntry.create!(
        account_id: @account_id, question: attrs[:question], answer: attrs[:answer],
        origin: 'manual', auto_approved: false, created_by_id: @user&.id
      )
    end
    index!(entry)
    entry
  rescue ActiveRecord::RecordInvalid => e
    raise Error, e.record.errors.full_messages.to_sentence
  rescue AiTools::Limits::LimitError => e
    raise Error, e.message
  end

  def update(entry, question:, answer:)
    attrs = validated_attributes(question, answer)
    ensure_unique!(attrs[:question_normalized], except: entry)
    ensure_index_credits!
    ActiveRecord::Base.transaction do
      ensure_source!
      entry.update!(question: attrs[:question], answer: attrs[:answer])
      sync_linked_query!(entry)
    end
    index!(entry)
    entry
  rescue ActiveRecord::RecordInvalid => e
    raise Error, e.record.errors.full_messages.to_sentence
  rescue AiTools::Limits::LimitError => e
    raise Error, e.message
  end

  def destroy(entry)
    query = linked_query(entry)
    if query && query.fix_status == 'approved'
      Ai::GapFixReverter.new(query).call
    else
      key = entry_key(entry)
      entry.destroy!
      Ai::RagIndexer.cleanup_file(@account_id, key) if key.present?
    end
    entry
  rescue Ai::GapFixReverter::Error => e
    raise Error, e.message
  end

  private

  def validated_attributes(question, answer)
    text_question = question.to_s.squish
    text_answer = answer.to_s.strip
    raise Error, 'The question is empty.' if text_question.blank?
    raise Error, 'The answer is empty.' if text_answer.blank?
    if text_question.length > Ai::GapFaqWriter::QUESTION_MAX
      raise Error, "The question must be #{Ai::GapFaqWriter::QUESTION_MAX} characters or fewer."
    end
    raise Error, "The answer must be #{Ai::GapFaqWriter::ANSWER_MAX} characters or fewer." if text_answer.length > Ai::GapFaqWriter::ANSWER_MAX

    { question: text_question, answer: text_answer,
      question_normalized: AiToolsAiUnansweredQuery.normalize(text_question).first(500) }
  end

  def ensure_index_credits!
    AiTools::RagReindexQuota.ensure_available!(
      @account_id, message: 'Not enough AI credits to index this answer. Please top up AI credits and try again.'
    )
  end

  def ensure_unique!(normalized, except: nil)
    scope = AiToolsAiGapFaqEntry.where(account_id: @account_id, question_normalized: normalized)
    scope = scope.where.not(id: except.id) if except
    raise Error, 'A saved answer for this question already exists.' if scope.exists?
  end

  def ensure_source!
    existing = AiToolsRagSource.find_by(account_id: @account_id, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME)
    return existing if existing

    AiTools::Limits.check!(@account_id, 'rag_sources')
    config = { 'type' => 'rag_site', 'source_type' => 'file', 'enabled' => true, 'exclude' => [], 'selector' => '',
               'source_key' => "file://#{SecureRandom.uuid}" }
    AiToolsRagSource.create!(account_id: @account_id, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME, default_value: config,
                         value: config, is_active: true)
  rescue AiTools::Limits::LimitError => e
    raise Error, e.message
  end

  def linked_query(entry)
    return unless entry.query_id

    query = AiToolsAiUnansweredQuery.find_by(id: entry.query_id, account_id: @account_id)
    return unless query && query.ai_analysis.to_h['approved_entry_id'].to_i == entry.id

    query
  end

  def sync_linked_query!(entry)
    query = linked_query(entry)
    return unless query

    query.update!(ai_analysis: query.ai_analysis.to_h.merge(
      'approved_question' => entry.question, 'approved_answer' => entry.answer
    ))
  end

  def entry_key(entry)
    source = AiToolsRagSource.find_by(account_id: @account_id, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME)
    Ai::GapFaqWriter.entry_key(source, entry) if source
  end

  def index!(entry)
    Ai::GapFaqEntryIndexJob.perform_later(entry.id)
  end
end
