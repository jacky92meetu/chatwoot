require 'rails_helper'

RSpec.describe Ai::HubPlayground do
  let(:account) { instance_double(Account, id: 1) }
  let(:router) do
    instance_double(
      Ai::HubRouter,
      call: { reply: 'Hello', intent: 'greeting', source: 'direct', handoff: false },
      trace: { intent: 'greeting', route: 'direct', source: 'direct' }
    )
  end

  before do
    allow(Ai::HubRouter).to receive(:new).and_return(router)
  end

  it 'passes the optional test customer phone to the router' do
    described_class.new(account: account, message: 'check my order', customer_phone: '60123456789',
                        limited: false).call

    expect(Ai::HubRouter).to have_received(:new).with(hash_including(customer_phone: '+60123456789'))
  end

  it 'falls back to the default test phone when none is supplied' do
    described_class.new(account: account, message: 'check my order', limited: false).call

    expect(Ai::HubRouter).to have_received(:new).with(hash_including(customer_phone: '+60123456789'))
  end

  it 'rejects when AI is disabled for the account' do
    allow(Ai::Availability).to receive(:ensure!)
      .and_raise(Ai::Availability::DisabledError, Ai::Availability::DISABLED_MESSAGE)

    expect do
      described_class.new(account: account, message: 'hello', limited: false).call
    end.to raise_error(Ai::Availability::DisabledError, Ai::Availability::DISABLED_MESSAGE)
    expect(Ai::HubRouter).not_to have_received(:new)
  end

  it 'passes the playground session id through to the router' do
    described_class.new(account: account, message: 'check my order', session_id: 'session-123', limited: false).call

    expect(Ai::HubRouter).to have_received(:new).with(hash_including(session_id: 'session-123'))
  end
end
