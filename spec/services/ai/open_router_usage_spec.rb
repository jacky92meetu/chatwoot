require 'rails_helper'

RSpec.describe Ai::OpenRouter do
  let(:response) do
    Net::HTTPOK.new('1.1', '200', 'OK').tap do |r|
      allow(r).to receive(:body).and_return({ model: 'm/x', usage: { prompt_tokens: 10, completion_tokens: 4, cost: 0.0007 } }.to_json)
    end
  end

  before { allow_any_instance_of(Net::HTTP).to receive(:request).and_return(response) }

  it 'records usage with account and role' do
    client = described_class.new(api_key: 'k', account_id: 7, role: 'chat')

    expect { client.chat(model: 'm/x', messages: []) }.to change(AiToolsAiLlmUsage, :count).by(1)
    row = AiToolsAiLlmUsage.last
    expect([row.account_id, row.role, row.input_tokens, row.output_tokens, row.cost_usd.to_f]).to eq([7, 'chat', 10, 4, 0.0007])
  end

  it 'does not fail the call when recording fails' do
    allow(AiToolsAiLlmUsage).to receive(:create!).and_raise(StandardError, 'boom')

    expect(described_class.new(api_key: 'k').chat(model: 'm', messages: [])['model']).to eq('m/x')
  end

  it 'reranks documents and records the call as kind rerank' do
    body = { model: 'cohere/rerank-5-fast', results: [{ index: 1, relevance_score: 0.9 }, { index: 0, relevance_score: 0.1 }],
             usage: { total_tokens: 40, cost: 0.0001 } }.to_json
    allow(response).to receive(:body).and_return(body)
    client = described_class.new(api_key: 'k', account_id: 7, role: 'rerank', routing: 'nitro')

    expect(client.rerank('cohere/rerank-5-fast', 'q', %w[a b], top_n: 2)).to eq([{ index: 1, score: 0.9 }, { index: 0, score: 0.1 }])
    expect(AiToolsAiLlmUsage.last).to have_attributes(kind: 'rerank', role: 'rerank', input_tokens: 40)
  end
end
