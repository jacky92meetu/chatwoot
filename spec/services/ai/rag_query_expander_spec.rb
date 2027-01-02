require 'rails_helper'

RSpec.describe Ai::RagQueryExpander do
  it 'returns the model reply rather than the raw API response' do
    client = double(chat: { 'id' => 'gen-1', 'choices' => [{ 'message' => { 'content' => "balanced diet set\nextra" } }] })
    allow(Ai::LlmClients).to receive(:for).and_return(client)
    expander = described_class.new(cfg: { ai_tools_rag: { 'chatModel' => 'model' } }, account_id: 1)

    expect(expander.call(question: '3 set diet')).to eq('balanced diet set')
  end
end
