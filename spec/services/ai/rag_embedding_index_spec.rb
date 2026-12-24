require 'rails_helper'

RSpec.describe Ai::RagEmbeddingIndex do
  let(:account) { create(:account) }
  let(:rag_settings) do
    { 'embeddingModel' => 'qwen/qwen3-embedding-8b', 'embeddingDimensions' => 1024 }
  end
  let(:model_providers) do
    { 'embedding' => { 'provider' => 'openrouter', 'base_url' => 'https://openrouter.ai/api/v1' } }
  end

  it 'uses the legacy vector column until an account is cut over' do
    expect(described_class.column_for(account.id, rag_settings: rag_settings, model_providers: model_providers))
      .to eq('embedding')

    AiToolsRagEmbeddingState.create!(account: account, status: 'migrated', embedding_model: 'qwen/qwen3-embedding-8b',
                                     dimensions: 1024,
                                     embedding_provider_digest: described_class.provider_digest(model_providers),
                                     migrated_at: Time.current)

    expect(described_class.column_for(account.id, rag_settings: rag_settings, model_providers: model_providers))
      .to eq('embedding_1024')
  end

  it 'normalizes legacy vectors for legacy storage and rejects non-1024 vectors after cutover' do
    legacy = described_class.query_vector(
      account.id, Array.new(1536, 0.1), rag_settings: rag_settings, model_providers: model_providers
    )
    expect(legacy).to have_attributes(length: 4096)

    AiToolsRagEmbeddingState.create!(account: account, status: 'migrated', embedding_model: 'qwen/qwen3-embedding-8b',
                                     dimensions: 1024,
                                     embedding_provider_digest: described_class.provider_digest(model_providers),
                                     migrated_at: Time.current)

    expect(described_class.query_vector(
      account.id, Array.new(1024, 0.1), rag_settings: rag_settings, model_providers: model_providers
    ))
      .to have_attributes(length: 1024)
    expect do
      described_class.query_vector(
        account.id, Array.new(1536, 0.1), rag_settings: rag_settings, model_providers: model_providers
      )
    end
      .to raise_error(ArgumentError, /expected exactly 1024/)
  end

  it 'falls back to legacy vectors when the active model or dimensions differ from the migration' do
    AiToolsRagEmbeddingState.create!(account: account, status: 'migrated', embedding_model: 'qwen/qwen3-embedding-8b',
                                     dimensions: 1024,
                                     embedding_provider_digest: described_class.provider_digest(model_providers),
                                     migrated_at: Time.current)
    changed_model = rag_settings.merge('embeddingModel' => 'openai/text-embedding-3-small')
    changed_dimensions = rag_settings.merge('embeddingDimensions' => 0)

    expect(described_class.column_for(account.id, rag_settings: changed_model, model_providers: model_providers))
      .to eq('embedding')
    expect(described_class.query_vector(
      account.id, Array.new(1536, 0.1), rag_settings: changed_model, model_providers: model_providers
    ))
      .to have_attributes(length: 4096)
    expect(described_class.column_for(account.id, rag_settings: changed_dimensions, model_providers: model_providers))
      .to eq('embedding')
  end

  it 'falls back to legacy vectors when the embedding provider endpoint changes' do
    AiToolsRagEmbeddingState.create!(account: account, status: 'migrated', embedding_model: 'qwen/qwen3-embedding-8b',
                                     dimensions: 1024,
                                     embedding_provider_digest: described_class.provider_digest(model_providers),
                                     migrated_at: Time.current)
    changed_provider = { 'embedding' => { 'provider' => 'custom', 'base_url' => 'https://embeddings.example.test' } }

    expect(described_class.column_for(account.id, rag_settings: rag_settings, model_providers: changed_provider))
      .to eq('embedding')
    expect(described_class.query_vector(
      account.id, Array.new(1024, 0.1), rag_settings: rag_settings, model_providers: changed_provider
    )).to have_attributes(length: 4096)
  end

  it 'does not allow vector search until the active embedding identity is migrated' do
    expect(described_class.vector_search_compatible?(
      account.id, rag_settings: rag_settings, model_providers: model_providers
    )).to be(false)

    AiToolsRagEmbeddingState.create!(
      account: account, status: 'migrated', embedding_model: 'qwen/qwen3-embedding-8b',
      dimensions: 1024, embedding_provider_digest: described_class.provider_digest(model_providers),
      migrated_at: Time.current
    )

    expect(described_class.vector_search_compatible?(
      account.id, rag_settings: rag_settings, model_providers: model_providers
    )).to be(true)
    expect(described_class.vector_search_compatible?(
      account.id, rag_settings: rag_settings,
      model_providers: { 'embedding' => { 'provider' => 'custom', 'base_url' => 'https://other.test' } }
    )).to be(false)
  end

  it 'refuses to cut over until every document has a 1024-dimensional vector' do
    AiToolsRagSource.connection.execute(
      AiToolsRagSource.sanitize_sql_array(
        ['INSERT INTO ai_tools_docs (account_id, "pageContent", metadata) VALUES (?, ?, ?::jsonb)',
         account.id, 'legacy chunk', '{}']
      )
    )

    expect { described_class.mark_migrated!(account.id, 'qwen/qwen3-embedding-8b') }
      .to raise_error(/1 indexed chunks have no 1024-dimensional embedding/)
    expect(described_class.migrated?(account.id)).to be(false)
  end

  it 'can use the 1024-dimensional HNSW index for migrated-account retrieval' do
    connection = AiToolsRagSource.connection
    connection.execute('SET enable_seqscan = off')
    plan = connection.execute(
      'EXPLAIN SELECT id FROM ai_tools_docs WHERE embedding_1024 IS NOT NULL ' \
      "ORDER BY embedding_1024 <=> '[#{Array.new(1024, 0.1).join(',')}]'::vector LIMIT 5"
    ).values.flatten.join(' ')

    expect(plan).to include('ai_tools_docs_embedding_1024_hnsw_idx')
  ensure
    connection&.execute('RESET enable_seqscan')
  end
end
