require 'rails_helper'

describe AiReplyListener do
  let(:listener) { described_class.instance }
  let!(:account) { create(:account) }
  let(:channel) { create(:channel_api, account: account) }
  let(:inbox) { channel.inbox }
  let(:contact) { create(:contact, account: account, phone_number: '+60123456789') }
  let!(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, status: 'pending') }
  let(:takeover) { Ai::HumanTakeover.new(conversation) }

  before do
    inbox.channel.update!(additional_attributes: { managed_whatsapp: true })
    inbox.update!(ai_reply_settings: { reply_in_direct: true, human_takeover_enabled: true, human_takeover_minutes: 30 })
    N8nTenantRoute.create!(account_id: account.id, chatwoot_api_workflow_id: SecureRandom.uuid, bot_api_token: 'b',
                           agent_api_token: 'a', chatwoot_base_url: 'http://chatwoot:3000', is_active: true)
    allow(N8n::AiQuota).to receive(:available?).with(account.id).and_return(true)
    takeover.clear!
  end

  after { takeover.clear! }

  def owner_reply(content: 'Hi, I will handle this', attrs: { external_echo: true })
    create(:message, :bot_message, account: account, inbox: inbox, conversation: conversation,
                                   content: content, content_attributes: attrs)
  end

  def customer_message
    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: 'hello')
  end

  it 'answers customers normally when nobody replied' do
    allow(Ai::HubReplyJob).to receive(:perform_later)
    customer_message
    expect(Ai::HubReplyJob).to have_received(:perform_later).at_least(:once)
  end

  it 'pauses the AI after the owner replies from the phone and keeps the status pending' do
    owner_reply

    expect(Ai::HubReplyJob).not_to receive(:perform_later)
    customer_message
    expect(conversation.reload.status).to eq('pending')
  end

  it 'pauses the AI after an agent replies in Chatwoot' do
    agent = create(:user, account: account)
    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, sender: agent, content: 'On it')

    expect(takeover.active?).to be(true)
  end

  it 'ignores AI-generated replies and echoes of them' do
    owner_reply(content: 'AI answer', attrs: { ai_generated: true })
    expect(takeover.active?).to be(false)

    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, content: 'AI answer',
                     content_attributes: { ai_generated: true })
    owner_reply(content: 'AI answer')
    expect(takeover.active?).to be(false)
  end

  it 'resumes when the owner sends the resume keyword' do
    owner_reply
    owner_reply(content: ' /AI ')

    expect(takeover.active?).to be(false)
  end

  it 'resumes immediately when the conversation goes back to pending' do
    owner_reply
    conversation.update!(status: 'open')
    conversation.update!(status: 'pending')
    listener.conversation_status_changed(Events::Base.new('conversation.status_changed', Time.zone.now, conversation: conversation))

    expect(takeover.active?).to be(false)
  end

  it 'does nothing when disabled, or outside Personal WhatsApp inboxes' do
    inbox.update!(ai_reply_settings: { reply_in_direct: true, human_takeover_enabled: false })
    owner_reply
    expect(Ai::HumanTakeover.new(conversation).active?).to be(false)

    inbox.update!(ai_reply_settings: { reply_in_direct: true, human_takeover_enabled: true })
    inbox.channel.update!(additional_attributes: {})
    owner_reply
    expect(Ai::HumanTakeover.new(conversation).active?).to be(false)
  end

  it 'falls back to the account default and clamps the period' do
    inbox.update!(ai_reply_settings: { human_takeover_enabled: '', human_takeover_minutes: 99_999 })
    expect(Ai::HumanTakeover.settings_for(inbox)).to include('enabled' => true, 'minutes' => 1440)

    Ai::HumanTakeover.update!(account.id, enabled: false, minutes: 15)
    inbox.update!(ai_reply_settings: {})
    expect(Ai::HumanTakeover.settings_for(inbox)).to include('enabled' => false, 'minutes' => 15, 'keyword' => '/ai')
  end

  context 'with auto-return' do
    before do
      inbox.update!(ai_reply_settings: { reply_in_direct: true, human_takeover_enabled: true, human_takeover_minutes: 30,
                                         human_takeover_auto_return: true })
      conversation.update!(status: 'open', assignee: create(:user, account: account))
    end

    it 'schedules a return job after a human reply' do
      expect { owner_reply }.to have_enqueued_job(Ai::HumanTakeoverResumeJob)
    end

    it 'moves the open conversation back to pending and unassigns it' do
      message = owner_reply
      takeover.return_to_ai!(message.id)

      expect(conversation.reload).to have_attributes(status: 'pending', assignee_id: nil)
      expect(takeover.active?).to be(false)
    end

    it 'skips stale jobs, non-open conversations and disabled auto-return' do
      first = owner_reply
      owner_reply(content: 'again')
      expect(takeover.return_to_ai!(first.id)).to be(false)

      conversation.update!(status: 'resolved')
      expect(takeover.return_to_ai!(Redis::Alfred.get("ai-human-takeover:#{account.id}:#{conversation.id}:last"))).to be(false)

      inbox.update!(ai_reply_settings: { reply_in_direct: true, human_takeover_enabled: true, human_takeover_auto_return: false })
      expect { owner_reply }.not_to have_enqueued_job(Ai::HumanTakeoverResumeJob)
    end

    it 'ignores group chats' do
      contact.update!(identifier: '120363414404543503@g.us')

      expect { owner_reply }.not_to have_enqueued_job(Ai::HumanTakeoverResumeJob)
      expect(takeover.active?).to be(false)
    end
  end
end
