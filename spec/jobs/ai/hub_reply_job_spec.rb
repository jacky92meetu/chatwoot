require 'rails_helper'

RSpec.describe Ai::HubReplyJob do
  let(:account) { create(:account) }
  let(:error) do
    Ai::OpenRouter::RateLimitError.new('rate limited', status: 429, retry_after: 30)
  end

  before do
    router = instance_double(Ai::HubRouter)
    allow(router).to receive(:call).and_raise(error)
    allow(Ai::HubRouter).to receive(:new).and_return(router)
    allow(Ai::TypingIndicator).to receive(:with_typing).and_yield
  end

  it 'schedules a retry for a transient OpenRouter error instead of sending a fallback immediately' do
    expect(Ai::ChatwootClient).not_to receive(:new)

    expect { described_class.perform_now(account.id, 1, 1, 'hello') }
      .to have_enqueued_job(described_class)
  end

  it 'shows typing while the router is processing the reply' do
    expect { described_class.perform_now(account.id, 1, 1, 'hello') }
      .to have_enqueued_job(described_class)

    expect(Ai::TypingIndicator).to have_received(:with_typing).with(account_id: account.id, conversation_id: 1)
  end
end
