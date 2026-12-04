require 'rails_helper'

RSpec.describe Whatsapp::EvolutionProvisioner do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:client) { instance_double(Whatsapp::EvolutionClient, set_chatwoot: true, create_instance: true) }

  before do
    create(
      :whatsapp_connection,
      account: account,
      inbox: inbox,
      external_id: 'acct1-current-instance'
    )
    allow(Whatsapp::EvolutionClient).to receive(:new).and_return(client)
  end

  it 'disables the Evolution Chatwoot integration without deleting the instance' do
    described_class.new(account).suspend_account

    expect(client).to have_received(:set_chatwoot).with(
      'acct1-current-instance',
      hash_including(enabled: false)
    )
    expect(WhatsappConnection.find_by(account_id: account.id).metadata).to include('suspended_at')
  end

  it 're-enables the Evolution Chatwoot integration on resume' do
    described_class.new(account).resume_account

    expect(client).to have_received(:set_chatwoot).with(
      'acct1-current-instance',
      hash_including(enabled: true)
    )
    expect(WhatsappConnection.find_by(account_id: account.id).metadata).not_to include('suspended_at')
  end

  it 'repairs an inbox webhook that points at a previous Evolution instance' do
    inbox.channel.update!(webhook_url: 'http://evolution-api:8080/chatwoot/webhook/acct1-old-instance')

    described_class.new(account).sync_inbox(inbox)

    expect(inbox.channel.reload.webhook_url).to eq(
      'http://evolution-api:8080/chatwoot/webhook/acct1-current-instance'
    )
    expect(client).to have_received(:set_chatwoot).with('acct1-current-instance', anything)
  end

  it 'allows polling a connection whose detected phone matches itself' do
    record = WhatsappConnection.find_by(account_id: account.id)
    allow(client).to receive(:connect_instance).and_return(nil)
    allow(client).to receive(:instance_info).and_return(status: 'open', phone_number: '+15551234567')

    expect { described_class.new(account).connection_data(record.id) }.not_to raise_error
  end

  it 'rolls back a connection when the QR-detected phone belongs to another connection' do
    record = WhatsappConnection.find_by(account_id: account.id)
    other_inbox = create(:inbox, account: account)
    create(:whatsapp_connection, account: account, inbox: other_inbox, external_id: 'other-instance',
                                 phone_number: '+15559999999')
    allow(client).to receive(:connect_instance).and_return(nil)
    allow(client).to receive(:delete_instance).and_return(true)
    allow(client).to receive(:instance_info).and_return(status: 'open', phone_number: '+15559999999')

    expect do
      described_class.new(account).connection_data(record.id)
    end.to raise_error(Whatsapp::NumberRegistry::DuplicateNumberError)

    expect(WhatsappConnection.exists?(record.id)).to be(false)
    expect(Inbox.exists?(inbox.id)).to be(true)
  end

  it 'rejects a duplicate phone number before creating an inbox or instance' do
    allow(client).to receive(:create_instance).and_return(true)
    allow(client).to receive(:fetch_instances).and_return([])

    expect do
      described_class.new(account).create(label: 'Duplicate', phone_number: '+15551234567')
    end.to raise_error(Whatsapp::NumberRegistry::DuplicateNumberError, /already connected/)
    expect(client).not_to have_received(:create_instance)
  end
end
