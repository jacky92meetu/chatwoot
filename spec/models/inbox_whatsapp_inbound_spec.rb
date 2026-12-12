require 'rails_helper'

RSpec.describe Inbox, '#whatsapp_inbound_allowed?' do
  let(:account) { create(:account) }
  let(:channel) { create(:channel_api, account: account, additional_attributes: { 'managed_whatsapp' => true }) }
  let(:inbox) { channel.inbox }

  def allow!(ids)
    inbox.update!(ai_reply_settings: { 'inbound_mode' => 'selected', 'inbound_chat_ids' => ids })
  end

  it 'allows everything when the filter is not selected' do
    expect(inbox.whatsapp_inbound_allowed?('999@s.whatsapp.net')).to be(true)
  end

  it 'matches a direct JID exactly and by normalized phone number' do
    allow!(['60123456789@s.whatsapp.net'])

    expect(inbox.whatsapp_inbound_allowed?('60123456789@s.whatsapp.net')).to be(true)
    expect(inbox.whatsapp_inbound_allowed?('60123456789')).to be(true)
    expect(inbox.whatsapp_inbound_allowed?('99999999999@s.whatsapp.net')).to be(false)
  end

  it 'matches group JIDs exactly' do
    allow!(['120363414404543503@g.us'])

    expect(inbox.whatsapp_inbound_allowed?('120363414404543503@g.us')).to be(true)
    expect(inbox.whatsapp_inbound_allowed?('99999999999@g.us')).to be(false)
  end
end
