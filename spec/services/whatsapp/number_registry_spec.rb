require 'rails_helper'

RSpec.describe Whatsapp::NumberRegistry do
  let(:account) { create(:account) }
  let(:client) { instance_double(Whatsapp::EvolutionClient, fetch_instances: []) }
  let(:registry) { described_class.new(client: client) }
  let!(:connection) do
    create(
      :whatsapp_connection,
      account: account,
      phone_number: '+1 (555) 123-4567',
      external_id: 'linked-instance'
    )
  end

  before do
    allow(Whatsapp::EvolutionClient).to receive(:new).and_return(client)
  end

  it 'normalizes nil and empty numbers to an empty string' do
    expect(described_class.normalize(nil)).to eq('')
    expect(described_class.normalize('')).to eq('')
  end

  it 'rejects a number already linked to a Chatwoot inbox' do
    expect do
      registry.assert_available!('15551234567')
    end.to raise_error(Whatsapp::NumberRegistry::DuplicateNumberError, /already connected/)
  end

  it 'allows reconnecting the same connection' do
    expect do
      registry.assert_available!('+15551234567', except_id: connection.id)
    end.not_to raise_error
  end

  it 'rejects an unlinked Evolution instance with the same number' do
    connection.destroy!
    allow(client).to receive(:fetch_instances).and_return(
      [{ 'instance' => { 'instanceName' => 'orphan-instance', 'ownerJid' => '15551234567@s.whatsapp.net' } }]
    )

    expect do
      registry.assert_available!('15551234567')
    end.to raise_error(Whatsapp::NumberRegistry::DuplicateNumberError, /orphan instance/)
  end

  it 'does not match the instance currently being created' do
    allow(client).to receive(:fetch_instances).and_return(
      [{ 'instance' => { 'instanceName' => 'new-instance', 'ownerJid' => '15551234567@s.whatsapp.net' } }]
    )

    expect do
      registry.assert_available!('15551234567', except_id: connection.id, except_external_id: 'new-instance')
    end.not_to raise_error
  end
end
