require 'rails_helper'

RSpec.describe Ai::LlmClients do
  let(:cfg) do
    { openrouter: { api_key: 'or-key', base_url: nil },
      model_providers: { 'embedding' => { 'provider' => 'openai', 'api_key' => 'sk-1' },
                         'chat' => { 'provider' => 'openrouter', 'routing' => 'floor' },
                         'gap' => { 'provider' => 'custom', 'base_url' => 'https://llm.example.com/v1' } } }
  end

  def capture(client, method, *args)
    captured = nil
    allow(Net::HTTP).to receive(:new).and_wrap_original do |orig, *a|
      orig.call(*a).tap do |http|
        allow(http).to receive(:request) do |req|
          captured = [req.path, JSON.parse(req.body), req['Authorization']]
          Net::HTTPOK.new('1.1', '200', 'OK').tap { |r| allow(r).to receive(:body).and_return('{}') }
        end
      end
    end
    client.public_send(method, *args)
    captured
  end

  it 'uses the account OpenRouter key for roles without an entry' do
    path, _body, auth = capture(described_class.for(cfg, 'intent'), :chat, { model: 'm' })
    expect(path).to eq('/api/v1/chat/completions')
    expect(auth).to eq('Bearer or-key')
  end

  it 'sends the role provider key to OpenAI' do
    path, _body, auth = capture(described_class.for(cfg, 'embedding'), :embeddings, 'text-embedding-3-small', 'hi')
    expect(path).to eq('/v1/embeddings')
    expect(auth).to eq('Bearer sk-1')
  end

  it 'refuses to fall back to the OpenRouter key for another provider' do
    expect { described_class.for(cfg, 'gap') }.to raise_error(Ai::OpenRouter::Error, /No API key/)
  end

  it 'applies :floor to the model and flex as a service tier' do
    _p, body, = capture(described_class.for(cfg, 'chat'), :chat, { model: 'a/b', models: ['c/d', 'e/f:online'] })
    expect(body).to include('model' => 'a/b:floor', 'models' => ['c/d:floor', 'e/f:online'])

    flex = cfg.merge(model_providers: { 'chat' => { 'provider' => 'openrouter', 'routing' => 'flex' } })
    _p, body, = capture(described_class.for(flex, 'chat'), :chat, { model: 'a/b' })
    expect(body).to include('model' => 'a/b', 'service_tier' => 'flex')
  end

  it 'lets deep research inherit the gap provider until it has its own entry' do
    inherited = cfg.merge(model_providers: {
                            'gap' => { 'provider' => 'custom', 'base_url' => 'https://gap.example.com/v1',
                                       'api_key' => 'gap-key' }
                          })
    _path, _body, auth = capture(described_class.for(inherited, 'deep'), :chat, { model: 'm' })
    expect(auth).to eq('Bearer gap-key')

    model_only = cfg.merge(model_providers: {
                             'gap' => { 'provider' => 'custom', 'base_url' => 'https://gap.example.com/v1',
                                        'api_key' => 'gap-key' },
                             'deep' => { 'provider' => 'openrouter', 'routing' => 'default' }
                           })
    _path, _body, auth = capture(described_class.for(model_only, 'deep'), :chat, { model: 'm' })
    expect(auth).to eq('Bearer gap-key')

    own = cfg.merge(model_providers: {
                      'gap' => { 'provider' => 'custom', 'base_url' => 'https://gap.example.com/v1',
                                 'api_key' => 'gap-key' },
                      'deep' => { 'provider' => 'custom', 'base_url' => 'https://deep.example.com/v1',
                                  'api_key' => 'deep-key' }
                    })
    _path, _body, auth = capture(described_class.for(own, 'deep'), :chat, { model: 'm' })
    expect(auth).to eq('Bearer deep-key')
  end
end
