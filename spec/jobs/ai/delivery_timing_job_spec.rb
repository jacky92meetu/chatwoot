require 'rails_helper'

RSpec.describe Ai::DeliveryTimingJob do
  include ActiveJob::TestHelper

  let(:channel) { create(:channel_api, webhook_url: 'http://evolution-api:8080/chatwoot/webhook/acct1-test') }
  let(:conversation) { create(:conversation, account: channel.account, inbox: channel.inbox) }
  let(:received_at) { Time.zone.at(1_700_000_000) }
  let(:source) do
    create(:message, conversation: conversation, account: channel.account, inbox: channel.inbox,
                     source_id: 'WAID:IN1', created_at: received_at + 2)
  end
  let(:reply) do
    create(:message, conversation: conversation, account: channel.account, inbox: channel.inbox, message_type: :outgoing,
                     content_attributes: { ai_generated: true, ai_source_message_id: source.id }, created_at: received_at + 7)
  end
  let(:client) { instance_double(Whatsapp::EvolutionClient) }
  let(:inbound) { record('IN1', 0, 'ios') }

  before do
    allow(Whatsapp::EvolutionClient).to receive(:new).and_return(client)
    allow(Rails.logger).to receive(:info)
  end

  def record(id, offset, origin)
    { 'key' => { 'id' => id, 'fromMe' => true, 'remoteJid' => '123@g.us' },
      'messageTimestamp' => received_at.to_i + offset, 'source' => origin }
  end

  it 'logs the end-to-end time once Evolution has the sent reply' do
    allow(client).to receive(:find_messages).and_return([record('OUT1', 9, 'web'), inbound])

    described_class.perform_now(reply.id, (received_at + 10).to_f)

    expect(Rails.logger).to have_received(:info).with(
      a_string_including('ai_reply_ms=5000 whatsapp_in_ms=2000 whatsapp_out_ms=3000 end_to_end_ms=10000')
    )
  end

  it 'reports an unconfirmed send when Evolution has no sent reply' do
    allow(client).to receive(:find_messages).and_return([inbound])

    described_class.perform_now(reply.id, (received_at + 10).to_f)

    expect(Rails.logger).to have_received(:info).with(a_string_including('whatsapp_send=not_confirmed'))
  end

  it 'only tracks newly created AI replies' do
    payload = { event: 'message_created', id: 5, content_attributes: { 'ai_source_message_id' => 4 } }

    expect do
      described_class.track(payload.merge(event: 'message_updated'))
      described_class.track(payload.merge(content_attributes: {}))
    end.not_to have_enqueued_job(described_class)

    expect { described_class.track(payload) }.to have_enqueued_job(described_class)
  end
end
