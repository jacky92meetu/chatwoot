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

    described_class.perform_now(record.id)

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
    expect(client).to have_received(:embeddings).with('qwen/embed', record.question, dimensions: 1024)
  end
end
