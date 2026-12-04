require 'rails_helper'

RSpec.describe Whatsapp::OrphanInstanceCleanup do
  let(:account) { create(:account) }
  let(:linked_inbox) { create(:inbox, account: account) }
  let(:linked_connection) do
    create(
      :whatsapp_connection,
      account: account,
      inbox: linked_inbox,
      external_id: 'linked-instance',
      phone_number: '15550000001'
    )
  end
  let(:instances) do
    [
      { 'instance' => { 'instanceName' => 'linked-instance', 'ownerJid' => '15550000001@s.whatsapp.net' } },
      { 'instance' => { 'instanceName' => 'orphan-instance', 'ownerJid' => '15550000002@s.whatsapp.net',
                        'connectionStatus' => 'close' } }
    ]
  end
  let(:client) { instance_double(Whatsapp::EvolutionClient, fetch_instances: instances, delete_instance: true) }
  let(:cleanup) { described_class.new(client: client) }

  before do
    linked_connection
    allow(Whatsapp::EvolutionClient).to receive(:configured?).and_return(true)
  end

  it 'lists only instances without a valid Chatwoot inbox' do
    preview = cleanup.preview

    expect(preview.map { |entry| entry[:name] }).to eq(['orphan-instance'])
    expect(preview.first[:phone_number]).to eq('15550000002')
  end

  it 'never deletes an instance linked to a valid inbox' do
    cleanup.purge!

    expect(client).to have_received(:delete_instance).with('orphan-instance')
    expect(client).not_to have_received(:delete_instance).with('linked-instance')
  end
end
