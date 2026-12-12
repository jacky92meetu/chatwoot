require 'rails_helper'

RSpec.describe 'WhatsApp inbox audience', type: :request do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:channel) { create(:channel_api, account: account) }
  let(:inbox) { channel.inbox }
  let!(:connection) { create(:whatsapp_connection, account: account, inbox: inbox) }
  let(:auth_headers) { user.create_new_auth_token }

  it 'returns customers and groups for the inbound picker' do
    client = instance_double(Whatsapp::EvolutionClient)
    allow(Whatsapp::EvolutionClient).to receive(:new).and_return(client)
    allow(client).to receive(:fetch_contacts).with(connection.external_id).and_return(
      [
        { 'remoteJid' => '60123456789@s.whatsapp.net', 'pushName' => 'Alice' },
        { 'remoteJid' => '120363414404543503@g.us', 'isGroup' => true }
      ]
    )
    allow(client).to receive(:fetch_all_groups)
      .with(connection.external_id, get_participants: false)
      .and_return([{ 'id' => '120363414404543503@g.us', 'subject' => 'Sales', 'size' => 5 }])

    get "/api/v1/accounts/#{account.id}/whatsapp/local_whatsapp_connections/inbox/#{inbox.id}/audience",
        headers: auth_headers, as: :json

    expect(response).to have_http_status(:ok)
    body = response.parsed_body
    expect(body['contacts'].first).to include(
      'value' => '60123456789@s.whatsapp.net',
      'label' => 'Alice'
    )
    expect(body['contacts'].pluck('value')).not_to include('120363414404543503@g.us')
    expect(body['groups'].first).to include(
      'id' => '120363414404543503@g.us',
      'name' => 'Sales'
    )
  end
end
