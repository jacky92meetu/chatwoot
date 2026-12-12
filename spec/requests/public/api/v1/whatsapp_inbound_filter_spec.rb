require 'rails_helper'

RSpec.describe 'Personal WhatsApp inbound filter', type: :request do
  let(:account) { create(:account) }
  let(:channel) { create(:channel_api, account: account, additional_attributes: { 'managed_whatsapp' => true }) }
  let(:inbox) { channel.inbox }

  before do
    inbox.update!(
      ai_reply_settings: {
        'inbound_mode' => 'selected',
        'inbound_chat_ids' => ['60123456789@s.whatsapp.net']
      }
    )
  end

  it 'does not create a contact for a blocked chat' do
    expect do
      post "/public/api/v1/inboxes/#{channel.identifier}/contacts",
           params: { source_id: '99999999999@s.whatsapp.net', identifier: '99999999999@s.whatsapp.net', name: 'Blocked' },
           as: :json
    end.not_to change(Contact, :count)

    expect(response).to have_http_status(:no_content)
  end

  it 'creates a contact for an allowed chat' do
    expect do
      post "/public/api/v1/inboxes/#{channel.identifier}/contacts",
           params: { source_id: '60123456789@s.whatsapp.net', identifier: '60123456789@s.whatsapp.net', name: 'Allowed' },
           as: :json
    end.to change(Contact, :count).by(1)

    expect(response).to have_http_status(:ok)
  end

  it 'does not filter a normal API inbox' do
    channel.update!(additional_attributes: {})

    expect do
      post "/public/api/v1/inboxes/#{channel.identifier}/contacts",
           params: { source_id: '99999999999@s.whatsapp.net', identifier: '99999999999@s.whatsapp.net', name: 'Normal API' },
           as: :json
    end.to change(Contact, :count).by(1)
  end

  it 'does not create a message for a blocked chat' do
    contact = create(:contact, account: account, identifier: '99999999999@s.whatsapp.net')
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox, source_id: 'blocked-contact-1')
    conversation = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)

    expect do
      post "/public/api/v1/inboxes/#{channel.identifier}/contacts/#{contact_inbox.source_id}/" \
           "conversations/#{conversation.display_id}/messages",
           params: { content: 'Blocked message' }, as: :json
    end.not_to change(Message, :count)

    expect(response).to have_http_status(:no_content)
  end
end
