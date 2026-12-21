require 'rails_helper'

RSpec.describe Ai::CostCalculator do
  it 'returns formula details for calculated items' do
    calc = described_class.new({ 'package_size' => 100, 'input_tokens' => 1000, 'output_tokens' => 100,
                                 'input_price' => 1, 'output_price' => 2 })

    labels = calc.breakdown.map { |row| row[:label] }
    expect(labels).to include('Reply LLM cost', 'RAG re-index cost', 'Knowledge gap fix cost', 'Total provider cost')
    reply = calc.breakdown.find { |row| row[:key] == 'reply_cost' }
    expect(reply[:formula]).to include('100')
    expect(reply[:cycle]).to eq(calc.result['cycle']['reply_cost'])
    token_row = calc.breakdown.find { |row| row[:key] == 'reply_token_cost' }
    expect(token_row[:formula]).to include('input_tokens', 'input_price', 'output_tokens')
  end

  it 'fills feature token inputs from real usage when measured' do
    row = instance_double(Ai::UsageCostReport::Row,
                          replies: 10, input_tokens: 1000, output_tokens: 100,
                          playground_runs: 0, spoke_runs: 0,
                          feature_usage: { 'intent' => { 'input' => 500, 'output' => 50, 'count' => 5 },
                                           'gap' => { 'input' => 900, 'output' => 60, 'count' => 3 } })
    params = described_class.with_real_usage({ 'intent_input_tokens' => 1 }, row)

    expect(params['input_tokens']).to eq(100)
    expect(params['intent_input_tokens']).to eq(100)
    expect(params['intent_output_tokens']).to eq(10)
    expect(params['gap_input_tokens']).to eq(300)
    expect(params['gap_output_tokens']).to eq(20)
  end
end
