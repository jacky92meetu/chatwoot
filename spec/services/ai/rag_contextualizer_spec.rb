require 'rails_helper'

RSpec.describe Ai::RagContextualizer do
  it 'returns the generated page context and its metered usage' do
    cfg = { model_providers: { 'contextual' => { 'model' => 'openai/gpt-6-luna' } } }
    client = instance_double(Ai::OpenRouter)
    allow(Ai::LlmClients).to receive(:for).with(cfg, 'contextual', account_id: 12).and_return(client)
    allow(client).to receive(:chat).and_return(
      'choices' => [{ 'message' => { 'content' => 'This page explains refund eligibility.' } }],
      'usage' => { 'prompt_tokens' => 40, 'completion_tokens' => 9, 'cost' => 0.0001 }
    )
    result = described_class.new(cfg: cfg, account_id: 12).call(title: 'Refunds', page_content: 'Refunds are allowed within 30 days.')

    expect(result).to include(context: 'This page explains refund eligibility.', tokens: 49, cost: 0.0001, model: 'openai/gpt-6-luna')
  end
end
