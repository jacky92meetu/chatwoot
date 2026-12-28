require 'rails_helper'

RSpec.describe Ai::GapFixIndexJob do
  let(:account) { create(:account) }
  let(:record) do
    AiToolsAiUnansweredQuery.create!(account: account, question: 'What it eat', question_normalized: 'what it eat', reason: 'no_context',
                                 fix_status: 'approved')
  end

  before do
    allow_any_instance_of(described_class).to receive(:index_faq_source) # rubocop:disable RSpec/AnyInstance
    allow(Ai::HubRouter).to receive(:new)
  end

  it 'verifies a FAQ fix by retrieval without running the chat pipeline' do
    allow_any_instance_of(described_class).to receive(:verify_retrieval).and_return('passed' => true, 'source' => 'retrieval') # rubocop:disable RSpec/AnyInstance

    described_class.perform_now(record.id)

    expect(Ai::HubRouter).not_to have_received(:new)
    expect(record.reload.status).to eq('resolved')
  end

  it 'replays the full pipeline when full verification is on' do
    Ai::GapSettings.update!(account.id, 'fullVerify' => true)
    router = instance_double(Ai::HubRouter, call: { reply: 'Grass', source: 'ai_tools-rag', handoff: false }, unanswered: nil)
    allow(Ai::HubRouter).to receive(:new).with(hash_including(skip_intent: true)).and_return(router)
    job = described_class.new
    allow(job).to receive(:index_faq_source_with_quota)
    expect(job).to receive(:verify_retrieval).with(record).and_return(
      'passed' => true, 'queries' => [{ 'question' => record.question, 'passed' => true }]
    )

    job.perform(record.id)

    expect(record.reload.status).to eq('resolved')
  end

  it 'verifies approved keyword-rule replies through the intent router' do
    record.update!(ai_analysis: { 'approved_rule' => 'mwd_definition' })
    router = instance_double(
      Ai::HubRouter,
      call: { reply: 'MWD means Modified Wombaroo Diet.', source: 'direct', handoff: false },
      unanswered: nil,
      trace: { intent: 'mwd_definition', intent_source: 'keyword' }
    )
    allow(Ai::HubRouter).to receive(:new).with(hash_including(skip_intent: false)).and_return(router)

    described_class.perform_now(record.id, index_faq: false, intent_rule: true)

    expect(record.reload.status).to eq('resolved')
    expect(record.ai_analysis.dig('verification', 'passed')).to be(true)
  end

  it 'keeps an approved keyword rule unresolved when replay still cannot answer' do
    record.update!(status: 'resolved', resolved_at: Time.current,
                   ai_analysis: { 'approved_rule' => 'mwd_definition' })
    router = instance_double(
      Ai::HubRouter,
      call: { reply: '', source: 'ai_tools-rag', handoff: true },
      unanswered: record,
      trace: { intent: 'mwd_definition', intent_source: 'keyword' }
    )
    allow(Ai::HubRouter).to receive(:new).with(hash_including(skip_intent: false)).and_return(router)
    expect(AiTools::RagReindexQuota).not_to receive(:ensure_available!)

    described_class.perform_now(record.id, index_faq: false, intent_rule: true)

    expect(record.reload.status).to eq('open')
    expect(record.ai_analysis.dig('verification', 'passed')).to be(false)
  end

  it 'requests a 1024-dimensional embedding when verifying a migrated FAQ source' do
    source = AiToolsRagSource.create!(
      account: account, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME,
      default_value: { 'source_type' => 'url', 'url' => 'https://example.com/approved-faq',
                       'source_key' => 'https://example.com/approved-faq' },
      is_active: true
    )
    cfg = { ai_tools_rag: { 'embeddingModel' => 'qwen/embed', 'embeddingDimensions' => 1024, 'topK' => 4 } }
    vector = Array.new(1024, 0.1)
    client = instance_double(Ai::OpenRouter, embeddings: { 'data' => [{ 'embedding' => vector }] })
    AiToolsRagEmbeddingState.create!(
      account: account, status: 'migrated', embedding_model: 'qwen/embed', dimensions: 1024,
      embedding_provider_digest: Ai::RagEmbeddingIndex.provider_digest(cfg[:model_providers]),
      migrated_at: Time.current
    )
    allow(Ai::HubConfig).to receive(:load).with(account.id).and_return(cfg)
    allow(Ai::LlmClients).to receive(:for).with(cfg, 'embedding', account_id: account.id).and_return(client)
    allow(Ai::RagEmbeddingIndex).to receive(:query_vector).with(
      account.id, vector, rag_settings: cfg[:ai_tools_rag], model_providers: cfg[:model_providers]
    )
                                 .and_return(vector)
    job = described_class.new
    allow(job).to receive(:top_sites).and_return([source.default_value['source_key']])

    result = job.send(:verify_retrieval, record)

    expect(result['passed']).to be(true)
    expect(client).to have_received(:embeddings).with('qwen/embed', [record.question], dimensions: 1024)
  end

  it 'verifies retrieval for the approved question and each saved alternative question' do
    source = AiToolsRagSource.create!(
      account: account, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME,
      default_value: { 'source_type' => 'url', 'url' => 'https://example.com/approved-faq',
                       'source_key' => 'https://example.com/approved-faq' },
      is_active: true
    )
    entry = AiToolsAiGapFaqEntry.create!(
      account: account, query_id: record.id, question: record.question, answer: 'A'
    )
    AiToolsAiGapQueryAlias.create!(
      account: account, faq_entry: entry, question: 'How do I feed it?', normalized_question: 'how do i feed it?',
      origin: 'generated'
    )
    record.update!(ai_analysis: { 'approved_entry_id' => entry.id })
    cfg = { ai_tools_rag: { 'embeddingModel' => 'qwen/embed', 'topK' => 4 } }
    vectors = [[1.0, 0.0], [0.0, 1.0]]
    client = instance_double(
      Ai::OpenRouter,
      embeddings: { 'data' => vectors.each_with_index.map { |vector, index| { 'index' => index, 'embedding' => vector } } }
    )
    allow(Ai::HubConfig).to receive(:load).with(account.id).and_return(cfg)
    allow(Ai::RagEmbeddingIndex).to receive(:vector_search_compatible?).and_return(true)
    allow(Ai::LlmClients).to receive(:for).with(cfg, 'embedding', account_id: account.id).and_return(client)
    allow(Ai::RagEmbeddingIndex).to receive(:query_vector) { |_account_id, vector, **_options| vector }
    job = described_class.new
    entry_key = Ai::GapFaqWriter.entry_key(source, entry)
    allow(job).to receive(:top_sites) do |_rag, _account_id, vector|
      vectors.include?(vector) ? [entry_key] : []
    end

    result = job.send(:verify_retrieval, record)

    expect(result['passed']).to be(true)
    expect(result['queries'].pluck('question')).to contain_exactly(record.question, 'How do I feed it?')
    expect(client).to have_received(:embeddings).with('qwen/embed', [record.question, 'How do I feed it?'])

    allow(job).to receive(:top_sites) do |_rag, _account_id, vector|
      vector == vectors.first ? [entry_key] : []
    end
    expect(job.send(:verify_retrieval, record)['passed']).to be(false)

    allow(job).to receive(:top_sites).and_return(["#{source.default_value['source_key']}#page=another-entry"])
    expect(job.send(:verify_retrieval, record)['passed']).to be(false)
  end

  it 'generates and indexes alternate FAQ questions before verification' do
    entry = AiToolsAiGapFaqEntry.create!(
      account: account, query_id: record.id, question: record.question, answer: 'A'
    )
    record.update!(ai_analysis: { 'approved_entry_id' => entry.id })
    source = AiToolsRagSource.create!(
      account: account, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME,
      default_value: { 'source_type' => 'file', 'source_key' => 'file://faq' }, is_active: true
    )
    cfg = { ai_tools_rag: { 'chatModel' => 'provider/model' } }
    generator = instance_double(Ai::GapQueryAliasGenerator, call: ['How do I ask this differently?'])
    allow(Ai::HubConfig).to receive(:load).with(account.id).and_return(cfg)
    allow(Ai::GapQueryAliasGenerator).to receive(:new).with(cfg: cfg, account_id: account.id).and_return(generator)
    allow(Ai::RagIndexer).to receive(:index_entry)
    allow_any_instance_of(described_class).to receive(:index_faq_source).and_call_original # rubocop:disable RSpec/AnyInstance

    expect(entry.query_aliases.count).to eq(0)
    described_class.new.send(:index_faq_source, record)

    expect(generator).to have_received(:call).with(question: entry.question)
    expect(entry.query_aliases.pluck(:question)).to eq(['How do I ask this differently?'])
    expect(Ai::RagIndexer).to have_received(:index_entry).with(
      account, source, Ai::GapFaqWriter.entry_key(source, entry), include('How do I ask this differently?')
    )
  end

  it 'reuses current-version paraphrases already generated during gap analysis' do
    entry = AiToolsAiGapFaqEntry.create!(
      account: account, query_id: record.id, question: record.question, answer: 'A'
    )
    record.update!(
      ai_analysis: {
        'approved_entry_id' => entry.id,
        'diagnostics' => {
          'query_expansion_version' => Ai::GapAnalyzer::EXPANSION_VERSION,
          'query_expansions' => ['What does it usually eat?', 'What food does this animal consume?']
        }
      }
    )
    source = AiToolsRagSource.create!(
      account: account, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME,
      default_value: { 'source_type' => 'file', 'source_key' => 'file://faq' }, is_active: true
    )
    allow(Ai::RagIndexer).to receive(:index_entry)
    allow_any_instance_of(described_class).to receive(:index_faq_source).and_call_original # rubocop:disable RSpec/AnyInstance
    expect(Ai::GapQueryAliasGenerator).not_to receive(:new)

    described_class.new.send(:index_faq_source, record)

    expect(entry.query_aliases.pluck(:question)).to contain_exactly(
      'What does it usually eat?', 'What food does this animal consume?'
    )
    expect(Ai::RagIndexer).to have_received(:index_entry).with(
      account, source, Ai::GapFaqWriter.entry_key(source, entry), include('What food does this animal consume?')
    )
  end

  it "saves the customer's own wording as an alias of an English FAQ question" do
    entry = AiToolsAiGapFaqEntry.create!(account: account, query_id: record.id, question: 'What is MWD?', answer: 'A')
    record.update!(ai_analysis: { 'approved_entry_id' => entry.id })
    AiToolsRagSource.create!(
      account: account, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME,
      default_value: { 'source_type' => 'file', 'source_key' => 'file://faq' }, is_active: true
    )
    generator = instance_double(Ai::GapQueryAliasGenerator, call: ['What does MWD mean?'])
    allow(Ai::HubConfig).to receive(:load).and_return({ ai_tools_rag: { 'chatModel' => 'provider/model' } })
    allow(Ai::GapQueryAliasGenerator).to receive(:new).and_return(generator)
    allow(Ai::RagIndexer).to receive(:index_entry)
    allow_any_instance_of(described_class).to receive(:index_faq_source).and_call_original # rubocop:disable RSpec/AnyInstance

    described_class.new.send(:index_faq_source, record)

    expect(entry.query_aliases.pluck(:question)).to contain_exactly(record.question, 'What does MWD mean?')
  end

  it 'indexes and verifies the original FAQ when alternate-question generation fails' do
    entry = AiToolsAiGapFaqEntry.create!(
      account: account, query_id: record.id, question: record.question, answer: 'A'
    )
    record.update!(ai_analysis: { 'approved_entry_id' => entry.id })
    source = AiToolsRagSource.create!(
      account: account, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME,
      default_value: { 'source_type' => 'file', 'source_key' => 'file://faq' }, is_active: true
    )
    cfg = { ai_tools_rag: { 'chatModel' => 'provider/model' } }
    generator = instance_double(Ai::GapQueryAliasGenerator)
    allow(generator).to receive(:call).and_raise(Ai::GapQueryAliasGenerator::Error, 'provider unavailable')
    allow(Ai::HubConfig).to receive(:load).with(account.id).and_return(cfg)
    allow(Ai::GapQueryAliasGenerator).to receive(:new).with(cfg: cfg, account_id: account.id).and_return(generator)
    allow(Ai::RagIndexer).to receive(:index_entry)
    allow_any_instance_of(described_class).to receive(:index_faq_source).and_call_original # rubocop:disable RSpec/AnyInstance

    error = described_class.new.send(:index_faq_source, record)

    expect(error).to eq('provider unavailable')
    expect(entry.query_aliases).to be_empty
    expect(Ai::RagIndexer).to have_received(:index_entry).with(
      account, source, Ai::GapFaqWriter.entry_key(source, entry), entry.indexed_text
    )
    expect(described_class.new.send(:verification_questions, record, true)).to eq([record.question])
  end

  it 'stores the alternate-question generation error with the verification result' do
    job = described_class.new
    allow(job).to receive(:index_faq_source_with_quota).and_return('provider unavailable')
    allow(job).to receive(:verify_with).and_return('passed' => true, 'source' => 'retrieval')

    job.perform(record.id)

    expect(record.reload.ai_analysis.dig('verification', 'alias_generation_error')).to eq('provider unavailable')
    expect(record.status).to eq('resolved')
  end
end
