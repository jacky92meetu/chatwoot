require 'rails_helper'

describe AiReplyListener do
  let(:listener) { described_class.instance }
  let!(:account) { create(:account) }
  let(:channel) { create(:channel_api, account: account) }
  let(:inbox) { channel.inbox }
  let(:contact) { create(:contact, account: account, phone_number: '+60123456789') }
  let!(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, status: 'pending') }
  let(:message) do
    create(
      :message,
      :bot_message,
      account: account,
      inbox: inbox,
      conversation: conversation,
      content: '@bot help',
      source_id: 'self-chat-1',
      content_attributes: { external_echo: true }
    )
  end
  let(:event) { Events::Base.new('message.created', Time.zone.now, message: message) }

  before do
    inbox.channel.update!(additional_attributes: { managed_whatsapp: true })
    WhatsappConnection.create!(
      account_id: account.id,
      inbox_id: inbox.id,
      inbox_name: inbox.name,
      inbox_identifier: inbox.channel.identifier,
      external_id: 'acct-self-chat',
      phone_number: '60123456789',
      status: 'open',
      metadata: {}
    )
    AiToolsTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
    allow(AiTools::AiQuota).to receive(:available?).with(account.id).and_return(true)
  end

  def enable_self_chat
    inbox.update!(ai_reply_settings: { reply_to_self: true, reply_in_direct: true, keyword: 'bot' })
  end

  it 'enqueues an AI reply for an @bot self-chat message when enabled' do
    enable_self_chat

    expect(Ai::HubReplyJob).to receive(:perform_later).once
    listener.message_created(event)
  end

  it 'does not reply to a self-chat trigger while the AI is paused' do
    enable_self_chat
    takeover = Ai::HumanTakeover.new(conversation)
    takeover.pause!

    expect(Ai::HubReplyJob).not_to receive(:perform_later)
    listener.message_created(event)
  ensure
    takeover&.clear!
  end

  it 'ignores self-chat when the inbox setting is disabled' do
    inbox.update!(ai_reply_settings: { reply_to_self: false, reply_in_direct: true, keyword: 'bot' })

    expect(Ai::HubReplyJob).not_to receive(:perform_later)
    listener.message_created(event)
  end

  it 'ignores an AI-generated self-chat message' do
    enable_self_chat
    message.update!(content_attributes: { external_echo: true, ai_generated: true })

    expect(Ai::HubReplyJob).not_to receive(:perform_later)
    listener.message_created(event)
  end

  it 'does not enqueue the same self-chat source twice' do
    enable_self_chat

    expect(Ai::HubReplyJob).to receive(:perform_later).once
    listener.message_created(event)
    listener.message_created(event)
  end

  it 'enqueues an AI reply for a same-number outgoing self-chat message from the WhatsApp service user' do
    enable_self_chat
    message.update!(
      message_type: 'outgoing',
      content_attributes: {},
      source_id: 'self-chat-outgoing-1',
      sender: Whatsapp::ServiceUser.for(account)
    )

    expect(Ai::HubReplyJob).to receive(:perform_later).once
    listener.message_created(event)
  end

  it 'does not trigger AI from an agent-authored outgoing message' do
    enable_self_chat
    message.update!(
      message_type: 'outgoing',
      content: 'how can I help you?',
      content_attributes: {},
      source_id: 'agent-outgoing-1',
      sender: create(:user, account: account)
    )

    expect(Ai::HubReplyJob).not_to receive(:perform_later)
    listener.message_created(event)
  end

  it 'enqueues an AI reply for an outgoing allowlisted group message' do
    group_id = '120363000000000000@g.us'
    group_contact = create(:contact, account: account, name: 'Test Group (GROUP)', identifier: group_id)
    group_contact.update!(custom_attributes: { whatsapp_chat_id: group_id })
    group_conversation = create(:conversation, account: account, inbox: inbox, contact: group_contact, status: 'pending')
    group_conversation.contact_inbox.update!(source_id: group_id)
    enable_self_chat
    inbox.update!(
      ai_reply_settings: {
        reply_to_self: true,
        reply_in_direct: true,
        reply_in_groups: true,
        group_ids: [group_id],
        keyword: '@bot'
      }
    )
    message.update!(
      message_type: 'outgoing',
      conversation: group_conversation,
      sender: group_contact,
      content_attributes: {},
      source_id: 'self-chat-group-1'
    )

    expect(Ai::HubReplyJob).to receive(:perform_later).once
    listener.message_created(event)
  end

  context 'when an own-number group message quotes an AI reply' do
    let(:group_id) { '120363000000000000@g.us' }
    let(:followup) { true }
    let(:group_conversation) do
      group_contact = create(:contact, account: account, name: 'Test Group (GROUP)', identifier: group_id)
      group_contact.update!(custom_attributes: { whatsapp_chat_id: group_id })
      create(:conversation, account: account, inbox: inbox, contact: group_contact, status: 'pending').tap do |conv|
        conv.contact_inbox.update!(source_id: group_id)
      end
    end
    let(:ai_message) do
      create(:message, message_type: 'outgoing', account: account, inbox: inbox, conversation: group_conversation,
                       content_attributes: { ai_generated: true })
    end

    before do
      enable_self_chat
      inbox.update!(ai_reply_settings: { reply_to_self: true, reply_in_groups: true, group_ids: [group_id],
                                         keyword: '@bot', followup_after_keyword: followup })
      message.update!(message_type: 'outgoing', conversation: group_conversation, sender: group_conversation.contact,
                      content: 'and then?', content_attributes: { in_reply_to: ai_message.id }, source_id: 'quote-1')
    end

    it 'replies without the keyword' do
      expect(Ai::HubReplyJob).to receive(:perform_later).once
      listener.message_created(event)
    end

    context 'when Continue after keyword is off' do
      let(:followup) { false }

      it 'does not reply' do
        expect(Ai::HubReplyJob).not_to receive(:perform_later)
        listener.message_created(event)
      end
    end
  end

  it 'ignores ordinary outgoing messages without an own-number conversation' do
    enable_self_chat
    other_contact = create(:contact, account: account, phone_number: '+60199999999')
    other_conversation = create(:conversation, account: account, inbox: inbox, contact: other_contact, status: 'open')
    message.update!(message_type: 'outgoing', conversation: other_conversation, content_attributes: {})

    expect(Ai::HubReplyJob).not_to receive(:perform_later)
    listener.message_created(event)
  end
end
