require 'rails_helper'

RSpec.describe Whatsapp::EvolutionClient do
  let(:client) { described_class.new(base_url: 'http://evolution-api:8080', api_key: 'secret') }

  it 'sends a presence update to the instance' do
    stub_request(:post, 'http://evolution-api:8080/chat/sendPresence/instance-1')
      .with(
        headers: { 'apikey' => 'secret', 'Content-Type' => 'application/json' },
        body: { number: '60123456789', presence: 'composing', delay: 20_000 }.to_json
      )
      .to_return(status: 201, body: { presence: 'composing' }.to_json)

    expect(client.send_presence('instance-1', '60123456789', presence: 'composing', delay: 20_000))
      .to eq('presence' => 'composing')
  end
end
