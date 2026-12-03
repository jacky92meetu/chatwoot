require 'rails_helper'

RSpec.describe Whatsapp::ConnectionAlerts do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }

  let!(:conversation) { create(:conversation, account: account, inbox: inbox, last_activity_at: Time.current) }

  before do
    create(:whatsapp_connection, account: account, inbox: inbox, status: 'disconnected')
  end

  def alert_messages
    Message.where(inbox_id: inbox.id).where(described_class::MARKER_QUERY, marker: described_class::MARKER)
  end

  describe '.sync' do
    context 'when the connection needs attention' do
      let(:health) { { state: 'disconnected', needs_attention: true, last_checked_at: Time.current } }

      it 'adds one activity warning to the active conversations' do
        create(:conversation, account: account, inbox: inbox, status: 'resolved', last_activity_at: Time.current)
        create(:conversation, account: account, inbox: inbox, last_activity_at: 30.days.ago)

        described_class.sync(inbox, health)

        expect(alert_messages.pluck(:conversation_id)).to contain_exactly(conversation.id)

        message = alert_messages.first
        expect(message.message_type).to eq('activity')
        expect(message.content).to match(/WhatsApp is disconnected/i)
        expect(message.content_attributes).to include(described_class::MARKER)
        expect(message.private).to be(false)
      end

      it 'does not duplicate warnings when the connection keeps flapping' do
        described_class.sync(inbox, health)

        expect { described_class.sync(inbox, health) }.not_to change(alert_messages, :count)
      end

      it 'keeps the conversation activity timestamp untouched' do
        last_activity_at = conversation.reload.last_activity_at

        described_class.sync(inbox, health)

        expect(conversation.reload.last_activity_at).to eq(last_activity_at)
      end
    end

    context 'when the connection recovers' do
      let(:healthy) { { state: 'connected', needs_attention: false, last_checked_at: Time.current } }

      it 'removes the warnings and broadcasts the removed message ids' do
        described_class.sync(inbox, { state: 'disconnected', needs_attention: true })
        message_ids = alert_messages.pluck(:id)
        allow(Rails.configuration.dispatcher).to receive(:dispatch)

        described_class.sync(inbox, healthy)

        expect(alert_messages.count).to eq(0)
        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
          Events::Types::WHATSAPP_CONNECTION_ALERTS_CLEARED,
          kind_of(ActiveSupport::TimeWithZone),
          hash_including(account_id: account.id, inbox_id: inbox.id, message_ids: message_ids)
        )
      end
    end

    context 'when the inbox is not a personal WhatsApp inbox' do
      let(:inbox) { create(:inbox, account: account) }

      it 'does not create warnings' do
        create(:conversation, account: account, inbox: inbox, last_activity_at: Time.current)

        described_class.sync(inbox, { state: 'disconnected', needs_attention: true })

        expect(alert_messages.count).to eq(0)
      end
    end
  end
end
