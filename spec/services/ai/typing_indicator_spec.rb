require 'rails_helper'

RSpec.describe Ai::TypingIndicator do
  let(:account) { create(:account) }
  let(:chatwoot_client) { instance_double(Ai::ChatwootClient, toggle_typing_status: true) }

  before do
    allow(Whatsapp::EvolutionClient).to receive(:configured?).and_return(false)
  end

  describe 'Chatwoot typing events' do
    it 'turns typing on and off with the conversation id' do
      indicator = described_class.new(account_id: account.id, conversation_id: 12, chatwoot_client: chatwoot_client)

      indicator.start
      indicator.stop

      expect(chatwoot_client).to have_received(:toggle_typing_status)
        .with(account.id, 12, 'on', is_private: false).ordered
      expect(chatwoot_client).to have_received(:toggle_typing_status)
        .with(account.id, 12, 'off', is_private: false).ordered
    end

    it 'turns typing off when the block raises' do
      allow(Ai::HubConfig).to receive(:load).and_return(
        tenant: { chatwoot_base_url: 'http://chatwoot:3000', bot_api_token: 'bot', agent_api_token: 'agent' }
      )
      allow(Ai::ChatwootClient).to receive(:new).and_return(chatwoot_client)

      expect do
        described_class.with_typing(account_id: account.id, conversation_id: 12) { raise 'boom' }
      end.to raise_error('boom')

      expect(chatwoot_client).to have_received(:toggle_typing_status)
        .with(account.id, 12, 'on', is_private: false)
      expect(chatwoot_client).to have_received(:toggle_typing_status)
        .with(account.id, 12, 'off', is_private: false)
    end

    it 'does not let a typing failure break the reply' do
      allow(chatwoot_client).to receive(:toggle_typing_status).and_raise(StandardError, 'down')
      indicator = described_class.new(account_id: account.id, conversation_id: 12, chatwoot_client: chatwoot_client)

      expect { indicator.start }.not_to raise_error
      expect { indicator.stop }.not_to raise_error
    end
  end

  describe 'managed WhatsApp presence' do
    let(:channel_api) { create(:channel_api, account: account) }
    let(:conversation) { create(:conversation, account: account, inbox: channel_api.inbox) }
    let(:evolution_client) { instance_double(Whatsapp::EvolutionClient) }
    let(:calls) { Queue.new }

    before do
      allow(Whatsapp::EvolutionClient).to receive(:configured?).and_return(true)
      create(:whatsapp_connection, account: account, inbox: channel_api.inbox, external_id: 'instance-1')
      conversation.contact.update!(identifier: '60123456789@s.whatsapp.net', phone_number: '+60123456789')
      allow(evolution_client).to receive(:send_presence) do |instance, number, presence:, delay:, **options|
        calls << [instance, number, presence, delay, options]
        sleep 0.01 if presence == 'composing'
      end
    end

    it 'sends composing presence and pauses it when done' do
      indicator = described_class.new(account_id: account.id, conversation_id: conversation.display_id,
                                      chatwoot_client: chatwoot_client, evolution_client: evolution_client)

      indicator.start
      composing = calls.pop

      expect(composing).to eq(
        ['instance-1', '60123456789@s.whatsapp.net', 'composing', described_class::EVOLUTION_PRESENCE_DELAY_MS, {}]
      )

      indicator.stop
      paused = calls.pop

      expect(paused).to eq(['instance-1', '60123456789@s.whatsapp.net', 'paused', 0, {}])
    end

    it 'does not send presence for an inbox without an Evolution connection' do
      conversation # create conversation before checking
      WhatsappConnection.where(inbox_id: channel_api.inbox.id).delete_all
      indicator = described_class.new(account_id: account.id, conversation_id: conversation.display_id,
                                      chatwoot_client: chatwoot_client, evolution_client: evolution_client)

      indicator.start
      indicator.stop

      expect(evolution_client).not_to have_received(:send_presence)
    end
  end
end
