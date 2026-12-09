require 'rails_helper'

RSpec.describe Ai::ModelPricing do
  let(:catalog) { { 'vendor/chat' => { 'input' => 0.2, 'output' => 0.8 }, 'vendor/embed' => { 'input' => 0.01, 'output' => 0.0 } } }

  before { allow(Ai::ModelPricing).to receive(:catalog).and_return(catalog) }

  it 'looks up a price ignoring the routing suffix and returns nil for unknown models' do
    expect(described_class.price('vendor/chat:nitro')).to eq('input' => 0.2, 'output' => 0.8)
    expect(described_class.price('vendor/unknown')).to be_nil
    expect(described_class.price('')).to be_nil
  end

  it 'converts OpenRouter per-token prices to USD per 1M tokens and survives bad payloads' do
    body = { data: [{ id: 'a/b', pricing: { prompt: '0.00000015', completion: '0.0000006' } }] }.to_json

    expect(described_class.send(:parse, body)).to eq('a/b' => { 'input' => 0.15, 'output' => 0.6 })
    expect(described_class.send(:parse, 'not json')).to eq({})
  end

  describe Ai::CostCalculator do
    let(:pricing) do
      { 'chat' => { model: 'vendor/chat', source: :set, price: catalog['vendor/chat'] },
        'embedding' => { model: 'vendor/embed', source: :set, price: catalog['vendor/embed'] } }
    end

    it 'prefers typed prices over model prices over defaults' do
      from_model = described_class.new({ 'chat_model' => 'vendor/chat' }, pricing: pricing)
      typed = described_class.new({ 'chat_model' => 'vendor/chat', 'input_price' => '1' }, pricing: pricing)
      plain = described_class.new({})

      expect(from_model.inputs.values_at('input_price', 'output_price')).to eq([0.2, 0.8])
      expect(from_model.sources['input_price']).to eq('chat')
      expect(typed.inputs['input_price']).to eq(1.0)
      expect(typed.inputs['output_price']).to eq(0.8)
      expect(plain.inputs['input_price']).to eq(0.15)
      expect(from_model.inputs['rag_price']).to eq(0.01)
    end

    it 'adds an intent cost per reply only when the intent model price is known' do
      intent = { 'intent' => { model: 'vendor/chat', source: :default, price: catalog['vendor/chat'] } }
      base = described_class.new({ 'package_size' => '100' }).result['cycle']['reply_cost']
      with_intent = described_class.new({ 'package_size' => '100' }, pricing: intent).result['cycle']['reply_cost']

      expect(with_intent).to be > base
    end
  end
end
