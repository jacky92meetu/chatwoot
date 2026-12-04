require 'rails_helper'

RSpec.describe 'Personal WhatsApp AI reply settings', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:headers) { admin.create_new_auth_token }
  let(:inbox) { create(:channel_api, account: account).inbox }

  before do
    inbox.channel.update!(additional_attributes: { managed_whatsapp: true })
    WhatsappConnection.create!(
      account_id: account.id,
      inbox_id: inbox.id,
      inbox_name: inbox.name,
      inbox_identifier: inbox.channel.identifier,
      external_id: 'acct1-wa-test',
      status: 'open',
      metadata: {}
    )
  end

  it 'updates the per-inbox AI reply settings' do
    patch "/api/v1/accounts/#{account.id}/inboxes/#{inbox.id}",
          params: {
            ai_reply_settings: {
              reply_in_direct: false,
              reply_in_groups: true,
              group_ids: ['123@g.us'],
              keyword: 'Bot',
              reply_to_customer: true,
              reply_to_self: true,
              followup_after_keyword: true
            }
          },
          headers: headers, as: :json

    expect(response).to have_http_status(:ok)
    expect(inbox.reload.ai_reply_settings).to include(
      'reply_in_direct' => false,
      'reply_in_groups' => true,
      'group_ids' => ['123@g.us'],
      'keyword' => 'Bot',
      'reply_to_customer' => true,
      'reply_to_self' => true,
      'followup_after_keyword' => true
    )
  end

  it 'returns groups from Evolution for the inbox' do
    client = instance_double(
      Whatsapp::EvolutionClient,
      fetch_all_groups: [
        { 'id' => '123@g.us', 'subject' => 'Team', 'size' => 4 },
        { 'id' => '456@g.us', 'name' => 'Fallback name', 'size' => 2 }
      ]
    )
    allow(Whatsapp::EvolutionClient).to receive(:new).and_return(client)

    get "/api/v1/accounts/#{account.id}/whatsapp/local_whatsapp_connections/inbox/#{inbox.id}/groups", headers: headers

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['groups']).to eq(
      [
        { 'id' => '123@g.us', 'name' => 'Team', 'size' => 4, 'picture_url' => nil },
        { 'id' => '456@g.us', 'name' => 'Fallback name', 'size' => 2, 'picture_url' => nil }
      ]
    )
  end
end
