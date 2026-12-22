require 'rails_helper'

RSpec.describe Ai::GapAnalyzer do
  let(:account) { create(:account) }
  let(:query) do
    AiToolsAiUnansweredQuery.create!(account: account, question: 'how to feed baby sugar glider',
                                 question_normalized: 'how to feed baby sugar glider', reason: 'no_context')
  end
  let(:analyzer) do
    described_class.new(query, settings: {}).tap do |instance|
      instance.instance_variable_set(:@cfg, { sites: [] })
      instance.instance_variable_set(:@rag, { 'topK' => 4, 'embeddingModel' => 'embed/model' })
      instance.instance_variable_set(:@model, 'gap/model')
      allow(instance).to receive(:connection).and_return(instance_double(ActiveRecord::ConnectionAdapters::PostgreSQLAdapter, select_value: 1))
      allow(instance).to receive(:embed_question).and_return([0.1, 0.2])
    end
  end

  let(:unrelated_row) { { 'content' => 'unrelated page', 'source' => 'https://example.com/unrelated', 'distance' => 0.9 } }
  let(:joey_row) do
    { 'content' => 'Hand Raising A Joey: wrap the joey in a blanket and administer milk', 'source' => 'https://example.com/joey',
      'score' => 2 }
  end

  before do
    allow(analyzer).to receive(:vector_matches).and_return([unrelated_row], [])
    allow(Ai::KeywordSearch).to receive(:search) do |question:, **|
      question == 'sugar glider joey' ? [joey_row] : []
    end
    allow(Ai::KeywordSearch).to receive(:terms).and_return(%w[glider sugar baby feed])
  end

  it 'expands a question with synonyms when the initial keyword search finds nothing' do
    allow(analyzer).to receive(:query_expansion_terms).and_return(['sugar glider joey'])

    diagnostics = analyzer.send(:diagnose)

    expect(analyzer).to have_received(:query_expansion_terms)
    expect(diagnostics['query_expansions']).to eq(['sugar glider joey'])
    expect(diagnostics['keyword'].first).to include('snippet' => a_string_including('Hand Raising A Joey'))
    expect(diagnostics['evidence'].map { |row| row['content'] }).to include(a_string_including('Hand Raising A Joey'))
  end

  it 'also expands when the initial keyword search already finds some content' do
    allow(analyzer).to receive(:query_expansion_terms).and_return(['sugar glider joey'])
    allow(Ai::KeywordSearch).to receive(:search).and_return([joey_row])

    diagnostics = analyzer.send(:diagnose)

    expect(analyzer).to have_received(:query_expansion_terms)
    expect(diagnostics['query_expansions']).to eq(['sugar glider joey'])
  end

  it 'returns normalized unique expansion phrases and ignores failures' do
    allow(analyzer).to receive(:llm_json).and_return(
      'queries' => [' sugar glider joey ', 'joey care', 'sugar glider joey', '', 'how to feed baby sugar glider']
    )

    expect(analyzer.send(:query_expansion_terms)).to eq(['sugar glider joey', 'joey care'])

    allow(analyzer).to receive(:llm_json).and_raise(StandardError, 'boom')
    expect(analyzer.send(:query_expansion_terms)).to eq([])
  end

  it 'includes search aliases in the analysis prompt without treating them as instructions' do
    messages = analyzer.send(:analysis_messages, {
                               'hint' => 'content_missing', 'top_k' => 4, 'docs_count' => 1,
                               'evidence' => [], 'query_expansions' => ['sugar glider joey']
                             })

    expect(messages.last[:content]).to include('SEARCH_ALIASES (never mention them): sugar glider joey')
  end
end
