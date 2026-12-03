require 'rails_helper'

RSpec.describe WhatsappConnection do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }

  describe '.health_state' do
    it 'maps provider statuses to agent-facing states' do
      expect(described_class.health_state('open')).to eq('connected')
      expect(described_class.health_state('connected')).to eq('connected')
      expect(described_class.health_state('connecting')).to eq('connecting')
      expect(described_class.health_state('close')).to eq('disconnected')
      expect(described_class.health_state('closed')).to eq('disconnected')
      expect(described_class.health_state('disconnected')).to eq('disconnected')
    end

    it 'falls back to unknown for missing or unrecognised statuses' do
      expect(described_class.health_state('queued')).to eq('unknown')
      expect(described_class.health_state(nil)).to eq('unknown')
    end
  end

  describe 'connection history' do
    it 'records created, status_changed and destroyed events' do
      connection = create(:whatsapp_connection, account: account, inbox: inbox, status: 'connecting')

      connection.update!(status: 'open')
      connection.update!(phone_number: '+15550000000')
      connection.destroy!

      events = WhatsappConnectionEvent.where(inbox_id: inbox.id).order(:id).pluck(:event, :status)
      expect(events).to eq([%w[created connecting], %w[status_changed open], %w[destroyed open]])
    end

    it 'exposes each event through push_event_data' do
      connection = create(:whatsapp_connection, account: account, inbox: inbox, status: 'open')
      connection.update!(status: 'close')

      event = connection.whatsapp_connection_events.order(:id).last.push_event_data

      expect(event).to include(
        'inbox_id' => inbox.id,
        'whatsapp_connection_id' => connection.id,
        'event' => 'status_changed',
        'status' => 'close'
      )
    end
  end

  describe 'health broadcasts' do
    before do
      allow(Rails.configuration.dispatcher).to receive(:dispatch)
    end

    it 'broadcasts the agent-safe health payload when a connection is created' do
      create(:whatsapp_connection, account: account, inbox: inbox, status: 'connecting')

      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::WHATSAPP_CONNECTION_UPDATED,
        kind_of(ActiveSupport::TimeWithZone),
        hash_including(
          account_id: account.id,
          inbox_id: inbox.id,
          whatsapp_health: hash_including(state: 'connecting', needs_attention: true),
          notify: false
        )
      )
    end

    it 'notifies when a connected inbox drops to an attention state' do
      connection = create(:whatsapp_connection, account: account, inbox: inbox, status: 'open')

      expect(Rails.configuration.dispatcher).to receive(:dispatch).with(
        Events::Types::WHATSAPP_CONNECTION_UPDATED,
        kind_of(ActiveSupport::TimeWithZone),
        hash_including(whatsapp_health: hash_including(state: 'disconnected'), notify: true)
      ).once

      connection.update!(status: 'close')
    end

    it 'does not notify again while the connection is already unhealthy' do
      connection = create(:whatsapp_connection, account: account, inbox: inbox, status: 'connecting')

      expect(Rails.configuration.dispatcher).to receive(:dispatch).with(
        Events::Types::WHATSAPP_CONNECTION_UPDATED,
        kind_of(ActiveSupport::TimeWithZone),
        hash_including(notify: false)
      ).once

      connection.update!(status: 'disconnected')
    end

    it 'enqueues the in-conversation alert sync when the status changes' do
      connection = create(:whatsapp_connection, account: account, inbox: inbox, status: 'open')

      expect { connection.update!(status: 'close') }
        .to have_enqueued_job(Whatsapp::ConnectionAlertsJob).with(inbox.id)
    end
  end
end
