require 'rails_helper'

RSpec.describe Ai::ReplySuggester do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:contact) { create(:contact, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }
  let(:client) { instance_double(Ai::OpenRouter) }

  before do
    allow(Ai::HubConfig).to receive(:load).and_return({ ai_tools_rag: { 'chatModel' => 'chat/model' }, sites: [] })
    allow(Ai::LlmClients).to receive(:for).and_return(client)
    allow(client).to receive(:chat).and_return({ 'choices' => [{ 'message' => { 'content' => 'We open at 9am.' } }] })
  end

  it 'drafts a reply from the latest customer message and charges the configured credits' do
    create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :incoming, content: 'When do you open?')
    allow(Ai::ActionCharges).to receive(:ensure_credits!)
    allow(Ai::ActionCharges).to receive(:charge!).and_return(2)

    result = described_class.new(conversation: conversation).call

    expect(result).to include(suggestion: 'We open at 9am.', credits_charged: 2, grounded: false)
    expect(client).to have_received(:chat) { |body| expect(body[:model]).to eq('chat/model') }
    expect(Ai::ActionCharges).to have_received(:charge!).with(account.id, 'reply_suggestion', hash_including(reason: 'reply_suggestion'))
  end

  it 'includes the agent instruction in the prompt' do
    create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :incoming, content: 'When do you open?')
    allow(Ai::ActionCharges).to receive(:ensure_credits!)
    allow(Ai::ActionCharges).to receive(:charge!).and_return(1)

    described_class.new(conversation: conversation, instruction: 'Mention free delivery').call

    expect(client).to have_received(:chat) do |body|
      expect(body[:messages].last[:content]).to include('Mention free delivery')
    end
  end

  it 'refuses when the conversation has no customer message' do
    expect { described_class.new(conversation: conversation).call }.to raise_error(described_class::Error)
  end

  it 'uses the latest non-AI outgoing message when there is no incoming message' do
    create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :outgoing, content: 'What is the price?')
    allow(Ai::ActionCharges).to receive(:ensure_credits!)
    allow(Ai::ActionCharges).to receive(:charge!).and_return(1)

    result = described_class.new(conversation: conversation).call

    expect(result[:suggestion]).to eq('We open at 9am.')
    expect(client).to have_received(:chat) { |body| expect(body[:messages].last[:content]).to include('What is the price?') }
  end

  it 'does not call the model when the feature is switched off' do
    Ai::ReplySuggestionFeature.update!(account.id, enabled: false)
    expect { described_class.new(conversation: conversation).call }.to raise_error(Ai::ReplySuggestionFeature::DisabledError)
    expect(client).not_to have_received(:chat)
  end

  it 'requests 1024 dimensions for Accuracy Plus RAG embeddings' do
    vector = Array.new(1024, 0.1)
    cfg = { ai_tools_rag: { 'embeddingModel' => 'qwen/embed', 'embeddingDimensions' => 1024 }, sites: [] }
    allow(Ai::HubConfig).to receive(:load).with(account.id).and_return(cfg)
    allow(Ai::LlmClients).to receive(:for).with(cfg, 'embedding', account_id: account.id).and_return(client)
    allow(client).to receive(:embeddings).with('qwen/embed', 'refund question', dimensions: 1024)
                                             .and_return('data' => [{ 'embedding' => vector }])
    allow(Ai::RagEmbeddingIndex).to receive(:query_vector).with(
      account.id, vector, rag_settings: cfg[:ai_tools_rag], model_providers: cfg[:model_providers]
    )
      .and_return(vector)

    result = described_class.new(conversation: conversation).send(:embed, cfg, cfg[:ai_tools_rag], 'refund question')

    expect(result).to eq(vector)
  end
end
