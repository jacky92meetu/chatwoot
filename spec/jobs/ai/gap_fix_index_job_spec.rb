require 'rails_helper'

RSpec.describe Ai::GapFixIndexJob do
  let(:account) { create(:account) }
  let(:record) do
    AiToolsAiUnansweredQuery.create!(account: account, question: 'What it eat', question_normalized: 'what it eat', reason: 'no_context',
                                 fix_status: 'approved')
  end

  before do
    allow_any_instance_of(described_class).to receive(:index_faq_source) # rubocop:disable RSpec/AnyInstance
    allow(Ai::HubRouter).to receive(:new)
  end

  it 'verifies a FAQ fix by retrieval without running the chat pipeline' do
    allow_any_instance_of(described_class).to receive(:verify_retrieval).and_return('passed' => true, 'source' => 'retrieval') # rubocop:disable RSpec/AnyInstance

    described_class.perform_now(record.id)

    expect(Ai::HubRouter).not_to have_received(:new)
    expect(record.reload.status).to eq('resolved')
  end

  it 'replays the full pipeline when full verification is on' do
    Ai::GapSettings.update!(account.id, 'fullVerify' => true)
    router = instance_double(Ai::HubRouter, call: { reply: 'Grass', source: 'ai_tools-rag', handoff: false }, unanswered: nil)
    allow(Ai::HubRouter).to receive(:new).with(hash_including(skip_intent: true)).and_return(router)

    described_class.perform_now(record.id)

    expect(record.reload.status).to eq('resolved')
  end
end
