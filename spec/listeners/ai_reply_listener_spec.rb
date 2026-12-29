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
    AiToolsTenantRoute.create!(
      account_id: account.id,
      chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token',
      agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000',
      is_active: true
    )
  end

  it 'enqueues the reply with the source message id when quota is available' do
    allow(AiTools::AiQuota).to receive(:available?).with(account.id).and_return(true)

    expect(Ai::HubReplyJob).to receive(:perform_later).with(
      account.id, conversation.display_id, inbox.id, message.content,
      conversation.custom_attributes, message.id, nil
    )

    listener.message_created(event)
  end

  it 'does not enqueue an AI reply when AI is disabled for the account' do
    Ai::Availability.update!(account.id, enabled: false)

    expect(Ai::HubReplyJob).not_to receive(:perform_later)
    listener.message_created(event)
  end

  it 'sends the quota handoff instead of enqueueing when quota is exhausted' do
    allow(AiTools::AiQuota).to receive(:available?).with(account.id).and_return(false)

    expect(listener).to receive(:send_quota_handoff).with(account.id, conversation, message.content, message.id, quote_reply: false)

    listener.message_created(event)
  end

  it 'skips a group unless the group is allowed for this inbox' do
    message.sender.update!(custom_attributes: { whatsapp_chat_id: '120363000000000000@g.us' })
    inbox.update!(ai_reply_settings: { reply_in_groups: false, group_ids: [] })
    allow(AiTools::AiQuota).to receive(:available?).with(account.id).and_return(true)

    expect(Ai::HubReplyJob).not_to receive(:perform_later)
    listener.message_created(event)
  end

  it 'allows AI replies in an allowlisted group only when a keyword is configured and present' do
    message.sender.update!(custom_attributes: { whatsapp_chat_id: '120363000000000000@g.us' })
    message.update!(content: '@bot help')
    inbox.update!(
      ai_reply_settings: {
        reply_in_groups: true,
        group_ids: ['120363000000000000@g.us'],
        keyword: '@bot'
      }
    )
    allow(AiTools::AiQuota).to receive(:available?).with(account.id).and_return(true)

    expect(Ai::HubReplyJob).to receive(:perform_later)
    listener.message_created(event)
  end

  it 'does not reply in an allowlisted group when the required keyword is empty' do
    message.sender.update!(custom_attributes: { whatsapp_chat_id: '120363000000000000@g.us' })
    inbox.update!(
      ai_reply_settings: {
        reply_in_groups: true,
        group_ids: ['120363000000000000@g.us'],
        keyword: ''
      }
    )

    expect(Ai::HubReplyJob).not_to receive(:perform_later)
    listener.message_created(event)
  end

  context 'when a group message replies to a previous message' do
    let(:group_id) { '120363000000000000@g.us' }
    let(:followup) { true }
    let(:ai_message) do
      create(:message, message_type: 'outgoing', account: account, inbox: inbox, conversation: conversation,
                       content_attributes: { ai_generated: true })
    end
    let(:human_message) do
      create(:message, message_type: 'outgoing', account: account, inbox: inbox, conversation: conversation)
    end
    let(:keyword) { '@bot' }

    before do
      message.sender.update!(custom_attributes: { whatsapp_chat_id: group_id })
      inbox.update!(ai_reply_settings: { reply_in_groups: true, group_ids: [group_id], keyword: keyword,
                                         followup_after_keyword: followup })
      allow(AiTools::AiQuota).to receive(:available?).with(account.id).and_return(true)
    end

    def reply_to(quoted)
      message.update!(content: 'and then?', content_attributes: { in_reply_to: quoted.id })
    end

    it 'replies without the keyword when it quotes an AI reply' do
      reply_to(ai_message)

      expect(Ai::HubReplyJob).to receive(:perform_later)
      listener.message_created(event)
    end

    context 'when no keyword is configured' do
      let(:keyword) { '' }

      it 'still replies to a quote of an AI reply' do
        reply_to(ai_message)

        expect(Ai::HubReplyJob).to receive(:perform_later)
        listener.message_created(event)
      end
    end

    it 'does not reply when it quotes a non-AI message' do
      reply_to(human_message)

      expect(Ai::HubReplyJob).not_to receive(:perform_later)
      listener.message_created(event)
    end

    context 'when Continue after keyword is off' do
      let(:followup) { false }

      it 'does not reply to a quote of an AI reply' do
        reply_to(ai_message)

        expect(Ai::HubReplyJob).not_to receive(:perform_later)
        listener.message_created(event)
      end
    end
  end

  it 'does not reply for a suspended account' do
    message.update!(content: 'Hello')
    inbox.account.update_columns(status: :suspended)
    allow(AiTools::AiQuota).to receive(:available?).with(account.id).and_return(true)

    expect(Ai::HubReplyJob).not_to receive(:perform_later)
    listener.message_created(event)
  end

  it 'requires the configured keyword when one is set' do
    inbox.update!(ai_reply_settings: { keyword: 'Bot' })
    allow(AiTools::AiQuota).to receive(:available?).with(account.id).and_return(true)

    expect(Ai::HubReplyJob).not_to receive(:perform_later)
    listener.message_created(event)
  end

  it 'allows a case-insensitive keyword match' do
    message.update!(content: 'Hello @Bot please help')
    inbox.update!(ai_reply_settings: { keyword: 'bot' })
    allow(AiTools::AiQuota).to receive(:available?).with(account.id).and_return(true)

    expect(Ai::HubReplyJob).to receive(:perform_later)
    listener.message_created(event)
  end

  it 'does not reply in a direct chat when Reply in direct chats is disabled' do
    inbox.update!(ai_reply_settings: { reply_in_direct: false })

    expect(Ai::HubReplyJob).not_to receive(:perform_later)
    listener.message_created(event)
  end

  it 'does not continue direct follow-ups when Continue after keyword is disabled' do
    message.update!(content: '@bot start', source_id: 'once-start')
    inbox.update!(ai_reply_settings: { keyword: '@bot', reply_in_direct: true, followup_after_keyword: false })
    followup = create(
      :message,
      message_type: 'incoming',
      account: account,
      inbox: inbox,
      conversation: conversation,
      content: 'follow-up without keyword',
      source_id: 'once-next'
    )
    allow(AiTools::AiQuota).to receive(:available?).with(account.id).and_return(true)

    expect(Ai::HubReplyJob).to receive(:perform_later).once
    listener.message_created(event)
    listener.message_created(Events::Base.new('message.created', Time.zone.now, message: followup))
  end

  it 'continues replying to follow-up messages after keyword activation when enabled' do
    message.update!(content: '@bot start', source_id: 'followup-start')
    inbox.update!(
      ai_reply_settings: {
        keyword: '@bot',
        reply_in_direct: true,
        followup_after_keyword: true
      }
    )
    followup = create(
      :message,
      message_type: 'incoming',
      account: account,
      inbox: inbox,
      conversation: conversation,
      content: 'what should I do next?',
      source_id: 'followup-next'
    )
    allow(AiTools::AiQuota).to receive(:available?).with(account.id).and_return(true)

    expect(Ai::HubReplyJob).to receive(:perform_later).twice
    listener.message_created(event)
    listener.message_created(Events::Base.new('message.created', Time.zone.now, message: followup))
  end

  it 'passes the customer WhatsApp phone to the AI job' do
    conversation.contact.update!(phone_number: '+60123456789')
    allow(AiTools::AiQuota).to receive(:available?).with(account.id).and_return(true)

    expect(Ai::HubReplyJob).to receive(:perform_later).with(
      account.id, conversation.display_id, inbox.id, message.content,
      conversation.custom_attributes, message.id, '+60123456789'
    )

    listener.message_created(event)
  end
end
