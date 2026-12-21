require 'rails_helper'

RSpec.describe Ai::RagReranker do
  let(:cfg) { { model_providers: { 'rerank' => { 'model' => 'test/rerank' } } } }
  let(:client) { instance_double(Ai::OpenRouter) }
  let(:rows) do
    [{ 'content' => 'first chunk', 'source' => 'a' }, { 'content' => 'second chunk', 'source' => 'b' },
     { 'content' => 'third chunk', 'source' => 'c' }]
  end

  it 'returns candidates ordered by rerank score and limited to top_k' do
    allow(client).to receive(:rerank).with('test/rerank', 'question', array_including(include('second chunk')), top_n: 2)
                                     .and_return([{ index: 1, score: 0.9 }, { index: 2, score: 0.5 }])
    result = described_class.new(cfg: cfg, account_id: 1, client: client).rerank(question: 'question', rows: rows, top_k: 2)

    expect(result[:reranked]).to be(true)
    expect(result[:rows].map { |r| r['source'] }).to eq(%w[b c])
  end

  it 'falls back to the original order when reranking fails' do
    allow(client).to receive(:rerank).and_raise(StandardError, 'boom')
    result = described_class.new(cfg: cfg, account_id: 1, client: client).rerank(question: 'question', rows: rows, top_k: 2)

    expect(result[:failed]).to be(true)
    expect(result[:rows].map { |r| r['source'] }).to eq(%w[a b])
  end
end
