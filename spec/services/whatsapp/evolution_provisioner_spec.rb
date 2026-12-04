require 'rails_helper'

RSpec.describe Whatsapp::EvolutionProvisioner do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:client) { instance_double(Whatsapp::EvolutionClient, set_chatwoot: true) }

  before do
    create(
      :whatsapp_connection,
      account: account,
      inbox: inbox,
      external_id: 'acct1-current-instance'
    )
    allow(Whatsapp::EvolutionClient).to receive(:new).and_return(client)
  end

  it 'repairs an inbox webhook that points at a previous Evolution instance' do
    inbox.channel.update!(webhook_url: 'http://evolution-api:8080/chatwoot/webhook/acct1-old-instance')

    described_class.new(account).sync_inbox(inbox)

    expect(inbox.channel.reload.webhook_url).to eq(
      'http://evolution-api:8080/chatwoot/webhook/acct1-current-instance'
    )
    expect(client).to have_received(:set_chatwoot).with('acct1-current-instance', anything)
  end
end
