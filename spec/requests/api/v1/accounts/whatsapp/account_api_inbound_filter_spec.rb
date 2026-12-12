require 'rails_helper'

RSpec.describe 'Account API personal WhatsApp inbound filter', type: :request do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:channel) { create(:channel_api, account: account) }
  let(:inbox) { channel.inbox }
  let!(:connection) { create(:whatsapp_connection, account: account, inbox: inbox) }
  let(:auth_headers) { user.create_new_auth_token }
  let(:allowed_id) { '120363414404543503@g.us' }
  let(:blocked_id) { '120363413625528743@g.us' }

  before do
    inbox.update!(
      ai_reply_settings: {
        'inbound_mode' => 'selected',
        'inbound_chat_ids' => [allowed_id]
      }
    )
  end

  it 'blocks contact creation for a non-allowed chat' do
    expect do
      post "/api/v1/accounts/#{account.id}/contacts", headers: auth_headers, as: :json,
           params: { inbox_id: inbox.id, name: 'Blocked Group', identifier: blocked_id }
    end.not_to change(Contact, :count)

    expect(response).to have_http_status(:no_content)
  end

  it 'creates a contact for an allowed chat' do
    expect do
      post "/api/v1/accounts/#{account.id}/contacts", headers: auth_headers, as: :json,
           params: { inbox_id: inbox.id, name: 'Allowed Group', identifier: allowed_id }
    end.to change(Contact, :count).by(1)

    expect(response).to have_http_status(:ok)
  end

  it 'blocks conversation creation for a non-allowed contact' do
    contact = create(:contact, account: account, identifier: blocked_id)
    create(:contact_inbox, contact: contact, inbox: inbox, source_id: SecureRandom.uuid)

    expect do
      post "/api/v1/accounts/#{account.id}/conversations", headers: auth_headers, as: :json,
           params: { inbox_id: inbox.id, contact_id: contact.id }
    end.not_to change(Conversation, :count)

    expect(response).to have_http_status(:no_content)
  end

  it 'blocks message creation for a non-allowed contact' do
    contact = create(:contact, account: account, identifier: blocked_id)
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox, source_id: SecureRandom.uuid)
    conversation = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)

    expect do
      post "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/messages",
           headers: auth_headers, as: :json, params: { content: 'Blocked message', message_type: 'incoming' }
    end.not_to change(Message, :count)

    expect(response).to have_http_status(:no_content)
  end
end
