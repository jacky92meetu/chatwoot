require 'rails_helper'

RSpec.describe Ai::GapQueryAliasGenerator do
  it 'returns distinct alternative questions without repeating the original' do
    cfg = { ai_tools_rag: { 'chatModel' => 'provider/model' } }
    client = instance_double(Ai::OpenRouter)
    allow(Ai::LlmClients).to receive(:for).with(cfg, 'gap', account_id: 7).and_return(client)
    allow(client).to receive(:chat).and_return(
      'choices' => [{
        'message' => {
          'content' => { 'queries' => ['How do I feed it?', 'What food should I give?', 'WHAT IS RON?', 'How do I feed it?'] }.to_json
        }
      }]
    )

    result = described_class.new(cfg: cfg, account_id: 7).call(question: 'What is RON?')

    expect(result).to eq(['How do I feed it?', 'What food should I give?'])
  end
end
