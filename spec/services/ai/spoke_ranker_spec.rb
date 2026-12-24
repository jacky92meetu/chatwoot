require 'rails_helper'

RSpec.describe Ai::SpokeRanker do
  let!(:account) { create(:account) }
  let(:template) { AiTools::SpokeTemplate.build(method: 'GET', url: 'https://api.test/items', headers: {}, body: nil) }
  let(:cfg) { { ai_tools_rag: { 'embeddingModel' => 'emb-model' }, model_providers: {} } }
  let(:embedder) { instance_double(Ai::OpenRouter) }
  let(:spokes) { AiToolsSpokeConfig.where(account_id: account.id, name: %w[order_status refund store_hours]).to_h { |s| [s.name, s.attributes] } }

  def unit_vector(index, dimensions = 4)
    Array.new(dimensions, 0.0).tap { |v| v[index] = 1.0 }
  end

  before do
    allow(AiTools::SpokeUrlGuard).to receive_messages(allowed?: true, template_error: nil)
    allow(AiTools::AiQuota).to receive(:available?).and_return(true)
    allow(Ai::SpokeEmbedJob).to receive(:enqueue)
    { 'order_status' => 'Use when asking about orders', 'refund' => 'Use when asking about refunds',
      'store_hours' => 'Use when asking opening hours' }.each do |name, intent|
      AiToolsSpokeConfig.create!(account: account, name: name, api_template: template, ai_intent_instruction: intent)
    end
    allow(Ai::LlmClients).to receive(:for).and_return(embedder)
    allow(embedder).to receive(:embeddings) do |_model, input, dimensions: nil|
      inputs = Array(input)
      data = inputs.each_with_index.map do |text, i|
        dimension = dimensions || 4
        { 'index' => i, 'embedding' => unit_vector(question_index(text), dimension) }
      end
      { 'data' => data }
    end
    Ai::SpokeRouting.update!(account.id, 'enabled' => true, 'topK' => 2, 'candidates' => 3)
    Ai::SpokeEmbedder.call(account.id, cfg: cfg)
  end

  def question_index(text)
    return 0 if text.match?(/order/i)
    return 1 if text.match?(/refund/i)

    2
  end

  def ranker
    described_class.new(cfg: cfg, account_id: account.id)
  end

  it 'returns nil when routing is off' do
    Ai::SpokeRouting.update!(account.id, 'enabled' => false)
    expect(ranker.rank('where is my order', spokes)).to be_nil
  end

  it 'ranks by embedding similarity and keeps the top K' do
    result = ranker.rank('where is my order', spokes)
    expect(result.source).to eq('embedding')
    expect(result.names.first).to eq('order_status')
    expect(result.names.size).to eq(2)
    expect(result.direct).to be_nil
  end

  it 'uses configured output dimensions when indexing and querying spokes' do
    dimensions_cfg = cfg.deep_dup
    dimensions_cfg[:ai_tools_rag]['embeddingDimensions'] = 1024
    Ai::SpokeEmbedder.call(account.id, cfg: dimensions_cfg)

    described_class.new(cfg: dimensions_cfg, account_id: account.id).rank('where is my order', spokes)

    expect(embedder).to have_received(:embeddings).with('emb-model', anything, dimensions: 1024).twice
  end

  it 'falls back (nil) and queues an embed run when a spoke has no current vector' do
    AiToolsSpokeConfig.where(account_id: account.id, name: 'refund').update_all(intent_embedding_digest: 'old') # rubocop:disable Rails/SkipsModelValidations
    expect(Ai::SpokeEmbedJob).to receive(:enqueue).with(account.id)
    expect(ranker.rank('where is my order', spokes)).to be_nil
  end

  context 'with the reranker' do
    before { Ai::SpokeRouting.update!(account.id, 'rerank' => true, 'directScore' => 80, 'directMargin' => 20) }

    it 'routes directly when the top score is clear' do
      allow(embedder).to receive(:rerank).and_return([{ index: 0, score: 0.95 }, { index: 1, score: 0.2 }])
      result = ranker.rank('where is my order', spokes)
      expect(result.source).to eq('rerank')
      expect(result.direct).to eq(result.names.first)
    end

    it 'leaves the choice to the LLM when scores are close' do
      allow(embedder).to receive(:rerank).and_return([{ index: 0, score: 0.6 }, { index: 1, score: 0.55 }])
      expect(ranker.rank('where is my order', spokes).direct).to be_nil
    end

    it 'uses the embedding order when the rerank call fails' do
      allow(embedder).to receive(:rerank).and_raise(Ai::OpenRouter::Error, 'boom')
      expect(ranker.rank('where is my order', spokes)).to have_attributes(source: 'embedding', direct: nil)
    end
  end
end
