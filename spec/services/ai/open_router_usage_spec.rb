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

  it 'logs and records Responses API token counts' do
    usage = { input_tokens: 30, output_tokens: 8, input_tokens_details: { cached_tokens: 5 } }
    allow(response).to receive(:body).and_return({ model: 'm/x', usage: usage }.to_json)
    allow(Rails.logger).to receive(:info)

    described_class.new(api_key: 'k', account_id: 7, role: 'media', debug: true).responses(model: 'm/x', input: [])

    expect(Rails.logger).to have_received(:info).with(/\[Ai::LLM\] account=7 role=media .* in=30 out=8 cached=5/)
    expect(AiToolsAiLlmUsage.last).to have_attributes(input_tokens: 30, output_tokens: 8, cached_tokens: 5)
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

  describe 'OpenRouter routing' do
    def request_body
      body = nil
      allow_any_instance_of(Net::HTTP).to receive(:request) do |_http, req| # rubocop:disable RSpec/AnyInstance
        body = JSON.parse(req.body)
        response
      end
      yield
      body
    end

    it 'adds the floor variant to chat models and fallbacks' do
      body = request_body { described_class.new(api_key: 'k', routing: 'floor').chat(model: 'a/b', models: %w[c/d e/f:free], messages: []) }

      expect(body).to include('model' => 'a/b:floor', 'models' => %w[c/d:floor e/f:free])
    end

    it 'sends service_tier flex on chat and responses calls' do
      client = described_class.new(api_key: 'k', routing: 'flex')

      expect(request_body { client.chat(model: 'a/b', messages: []) }).to include('service_tier' => 'flex', 'model' => 'a/b')
      expect(request_body { client.responses(model: 'a/b', input: []) }).to include('service_tier' => 'flex')
    end

    it 'sorts embedding providers by price instead of changing the model slug' do
      body = request_body { described_class.new(api_key: 'k', routing: 'floor').embeddings('q/embed', 'hi') }

      expect(body).to include('model' => 'q/embed', 'provider' => { 'sort' => 'price' })
    end

    it 'leaves requests untouched without routing' do
      body = request_body { described_class.new(api_key: 'k', routing: 'default').chat(model: 'a/b', messages: []) }

      expect(body.keys).not_to include('service_tier', 'provider')
      expect(body['model']).to eq('a/b')
    end
  end
end
