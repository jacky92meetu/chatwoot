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

  it 'includes model-priced contextual indexing in each RAG re-index estimate' do
    calc = described_class.new(
      {
        'rag_contextual_enabled' => 1,
        'contextual_pages_per_reindex' => 10,
        'contextual_input_tokens_per_page' => 1000,
        'contextual_output_tokens_per_page' => 35,
        'contextual_input_price' => 0.1,
        'contextual_output_price' => 0.5,
        'rag_tokens' => 200_000,
        'rag_reindexes' => 1,
        'days' => 1,
        'rag_price' => 0.02
      }
    )

    expect(calc.result['cycle']['rag_cost']).to be_within(0.000001).of(0.005175)
    expect(calc.breakdown.map { |row| row[:label] }).to include('Contextual indexing cost / re-index')
  end

  it 'includes contextual indexing tokens in credit-mode RAG usage' do
    calc = described_class.new(
      {
        'package_size' => 100,
        'rag_tokens' => 0,
        'rag_reindexes' => 1,
        'rag_tokens_per_credit' => 50_000,
        'rag_contextual_enabled' => 1,
        'contextual_pages_per_reindex' => 100,
        'contextual_input_tokens_per_page' => 1000,
        'contextual_output_tokens_per_page' => 35,
        'gap_fixes' => 0,
        'gap_credits' => 0,
        'days' => 1
      }
    )

    expect(calc.result['credit']).to include('rag_credits' => 3, 'replies' => 97)

    bounded = described_class.new(
      {
        'package_size' => 100,
        'rag_tokens' => 0,
        'rag_reindexes' => 0,
        'rag_contextual_enabled' => 1,
        'contextual_pages_per_reindex' => 100,
        'contextual_input_tokens_per_page' => 1000,
        'contextual_output_tokens_per_page' => 35,
        'gap_fixes' => 0,
        'gap_credits' => 0,
        'days' => 1
      }
    )

    expect(bounded.monthly_runs['rag']).to eq(48)
  end
end
