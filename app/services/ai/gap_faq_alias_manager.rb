class Ai::GapFaqAliasManager
  def initialize(entry:, query:)
    @entry = entry
    @query = query
  end

  def call
    aliases = query_expansion_aliases
    aliases = generated_aliases if aliases.length < 2
    persist_aliases(with_customer_question(aliases))
  rescue Ai::GapQueryAliasGenerator::Error => e
    Rails.logger.warn("[Ai::GapFixIndexJob] faq_entry=#{@entry.id} alias_generation_failed: #{e.message}")
    persist_aliases(with_customer_question([]))
    e.message.to_s.first(300)
  end

  private

  # The FAQ is written in English, so the customer's own wording must stay searchable.
  def with_customer_question(aliases)
    [@query.question.to_s.squish.first(500), *aliases]
      .reject(&:blank?)
      .uniq { |question| AiToolsAiUnansweredQuery.normalize(question) }
      .reject { |question| AiToolsAiUnansweredQuery.normalize(question) == @entry.question_normalized }
      .first(Ai::GapQueryAliasGenerator::MAX_ALIASES)
  end

  def query_expansion_aliases
    diagnostics = @query.ai_analysis.to_h['diagnostics'].to_h
    return [] unless diagnostics['query_expansion_version'] == Ai::GapAnalyzer::EXPANSION_VERSION

    Array(diagnostics['query_expansions'])
      .map { |question| question.to_s.squish.first(500) }
      .reject(&:blank?)
      .uniq { |question| AiToolsAiUnansweredQuery.normalize(question) }
      .reject { |question| AiToolsAiUnansweredQuery.normalize(question) == @entry.question_normalized }
      .first(Ai::GapQueryAliasGenerator::MAX_ALIASES)
  end

  def generated_aliases
    cfg = Ai::HubConfig.load(@entry.account_id)
    Ai::GapQueryAliasGenerator.new(cfg: cfg, account_id: @entry.account_id).call(question: @query.question)
  end

  def persist_aliases(aliases)
    @entry.with_lock do
      next unless @entry.query_aliases.count.zero?

      aliases.each do |question|
        @entry.query_aliases.create!(account_id: @entry.account_id, question: question, origin: 'generated')
      end
    end
    nil
  end
end
