require 'rails_helper'

describe AiReplyListener do
  let(:listener) { described_class.instance }
  let!(:account) { create(:account) }
  let!(:inbox) { create(:inbox, account: account) }
  let!(:conversation) { create(:conversation, account: account, inbox: inbox, status: 'pending') }
  let!(:message) do
    create(:message, message_type: 'incoming', account: account, inbox: inbox, conversation: conversation)
  end
  let!(:event) { Events::Base.new('message.created', Time.zone.now, message: message) }

  before do
    N8nTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
  end

  it 'enqueues the reply with the source message id when quota is available' do
    allow(N8n::AiQuota).to receive(:available?).with(account.id).and_return(true)

    expect(Ai::HubReplyJob).to receive(:perform_later).with(
      account.id, conversation.display_id, inbox.id, message.content,
      conversation.custom_attributes, message.id
    )

    listener.message_created(event)
  end

  it 'sends the quota handoff instead of enqueueing when quota is exhausted' do
    allow(N8n::AiQuota).to receive(:available?).with(account.id).and_return(false)

    expect(listener).to receive(:send_quota_handoff).with(account.id, conversation, message.content)

    listener.message_created(event)
  end
end
