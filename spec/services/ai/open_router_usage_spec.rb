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

    expect { client.chat(model: 'm/x', messages: []) }.to change(N8nAiLlmUsage, :count).by(1)
    row = N8nAiLlmUsage.last
    expect([row.account_id, row.role, row.input_tokens, row.output_tokens, row.cost_usd.to_f]).to eq([7, 'chat', 10, 4, 0.0007])
  end

  it 'does not fail the call when recording fails' do
    allow(N8nAiLlmUsage).to receive(:create!).and_raise(StandardError, 'boom')

    expect(described_class.new(api_key: 'k').chat(model: 'm', messages: [])['model']).to eq('m/x')
  end
end
