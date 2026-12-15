require 'rails_helper'

RSpec.describe Ai::ChatwootClient do
  let(:client) { described_class.new(base_url: 'http://chatwoot:3000', bot_token: 'bot', agent_token: 'agent') }

  it 'includes the source message id when quoting a reply' do
    allow(client).to receive(:post)

    client.send_message(1, 2, 'Hello', in_reply_to: 42)

    expect(client).to have_received(:post).with(
      '/api/v1/accounts/1/conversations/2/messages',
      'bot',
      hash_including(content_attributes: hash_including(in_reply_to: 42))
    )
  end

  it 'posts typing status updates with a short timeout' do
    allow(client).to receive(:post_with_timeout)

    client.toggle_typing_status(1, 2, 'on')

    expect(client).to have_received(:post_with_timeout).with(
      '/api/v1/accounts/1/conversations/2/toggle_typing_status',
      'bot',
      { typing_status: 'on', is_private: false },
      open_timeout: 2, read_timeout: 3
    )
  end
end
