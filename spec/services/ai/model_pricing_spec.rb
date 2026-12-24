require 'rails_helper'

RSpec.describe Ai::ModelPricing do
  let(:catalog) { { 'vendor/chat' => { 'input' => 0.2, 'output' => 0.8 }, 'vendor/embed' => { 'input' => 0.01, 'output' => 0.0 } } }

  before { allow(Ai::ModelPricing).to receive(:catalog).and_return(catalog) }

  it 'looks up a price ignoring the routing suffix and returns nil for unknown models' do
    expect(described_class.price('vendor/chat:nitro')).to eq('input' => 0.2, 'output' => 0.8)
    expect(described_class.price('vendor/unknown')).to be_nil
    expect(described_class.price('')).to be_nil
  end

  it 'resolves the deep research model from the gap model when blank' do
    resolved = described_class.resolve('gap' => 'vendor/chat', 'deep' => '')
    expect(resolved['deep'][:model]).to eq('vendor/chat')
    expect(described_class.resolve('gap' => 'vendor/chat', 'deep' => 'vendor/embed')['deep'][:model]).to eq('vendor/embed')
  end

  it 'converts OpenRouter per-token prices to USD per 1M tokens and survives bad payloads' do
    body = { data: [{ id: 'a/b', pricing: { prompt: '0.00000015', completion: '0.0000006' } }] }.to_json

    expect(described_class.send(:parse, body)).to eq('a/b' => { 'input' => 0.15, 'output' => 0.6, 'request' => 0.0 })
    expect(described_class.send(:parse, 'not json')).to eq({})
  end

  it 'reads per-request rerank prices and defaults the rerank role to cohere/rerank-5-fast' do
    body = { data: [{ id: 'cohere/rerank-v3.5', pricing: { prompt: '0', completion: '0', request: '0.002' } }] }.to_json

    expect(described_class.send(:parse, body)['cohere/rerank-v3.5']['request']).to eq(0.002)
    expect(described_class.default_model('rerank')).to eq('cohere/rerank-5-fast')
  end

  it 'defaults contextual retrieval pricing to the Accuracy Plus model' do
    expect(described_class.default_model('contextual')).to eq('openai/gpt-6-luna')
  end

  describe Ai::CostCalculator do
    let(:pricing) do
      { 'chat' => { model: 'vendor/chat', source: :set, price: catalog['vendor/chat'] },
        'embedding' => { model: 'vendor/embed', source: :set, price: catalog['vendor/embed'] } }
    end

    it 'prefers model prices over typed prices, and typed prices over defaults' do
      from_model = described_class.new({ 'chat_model' => 'vendor/chat' }, pricing: pricing)
      typed = described_class.new({ 'chat_model' => 'vendor/chat', 'input_price' => '1' }, pricing: pricing)
      typed_only = described_class.new({ 'input_price' => '1' })
      plain = described_class.new({})

      expect(from_model.inputs.values_at('input_price', 'output_price')).to eq([0.2, 0.8])
      expect(from_model.sources['input_price']).to eq('chat')
      expect(typed.inputs['input_price']).to eq(0.2)
      expect(typed_only.inputs['input_price']).to eq(1.0)
      expect(plain.inputs['input_price']).to eq(0.15)
      expect(from_model.inputs['rag_price']).to eq(0.01)
    end

    it 'adds the rerank cost per reply from a token price or a per-request price' do
      per_token = { 'rerank' => { model: 'cohere/rerank-5-fast', source: :default, price: { 'input' => 0.02, 'output' => 0.0, 'request' => 0.0 } } }
      per_request = { 'rerank' => { model: 'cohere/rerank-v3.5', source: :set, price: { 'input' => 0.0, 'output' => 0.0, 'request' => 0.002 } } }
      params = { 'package_size' => '100', 'rerank_pct' => '100', 'rerank_tokens' => '1000' }
      base = described_class.new(params.merge('rerank_pct' => '0')).result['cycle']['reply_cost']

      by_token = described_class.new(params, pricing: per_token).result['cycle']['reply_cost']
      by_request = described_class.new(params, pricing: per_request).result['cycle']['reply_cost']

      expect(by_token - base).to be_within(1e-9).of(100 * 1000 * 0.02 / 1_000_000)
      expect(by_request - base).to be_within(1e-9).of(100 * 0.002)
    end

    it 'adds an intent cost per reply only when the intent model price is known' do
      intent = { 'intent' => { model: 'vendor/chat', source: :default, price: catalog['vendor/chat'] } }
      base = described_class.new({ 'package_size' => '100' }).result['cycle']['reply_cost']
      with_intent = described_class.new({ 'package_size' => '100' }, pricing: intent).result['cycle']['reply_cost']

      expect(with_intent).to be > base
    end

    it 'derives per-run costs from live prices, lets typed values win, and prices deep research on the deep model' do
      gap = { 'model' => 'vendor/chat', 'source' => :set, :price => catalog['vendor/chat'] }.symbolize_keys
      live = pricing.merge('gap' => gap, 'deep' => gap.merge(price: { 'input' => 1.0, 'output' => 2.0 }))
      calc = described_class.new({ 'gap_input_tokens' => '1000000', 'gap_output_tokens' => '0', 'gap_deep_pct' => '50' }, pricing: live)

      expect(calc.inputs['gap_cost']).to eq(0.2 + (0.5 * 1.0))
      expect(calc.inputs['spoke_cost']).to be_within(1e-9).of(((1500 * 0.2) + (600 * 0.8)) / 1_000_000.0)
      expect(calc.derived.keys).to include('gap_cost', 'playground_cost', 'spoke_cost')

      typed = described_class.new({ 'spoke_cost' => '0.5' }, pricing: live)
      expect(typed.inputs['spoke_cost']).to eq(0.5)
      expect(typed.derived).not_to have_key('spoke_cost')
      expect(described_class.new({}).inputs['spoke_cost']).to eq(0.0005)
    end
  end
end
