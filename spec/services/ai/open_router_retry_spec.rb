require 'rails_helper'

RSpec.describe Ai::OpenRouter do
  before do
    allow(Ai::RateLimiter).to receive(:acquire!).and_return(nil)
    allow(Ai::RateLimiter).to receive(:release)
  end

  def build_response(klass, code, message, body, headers = {})
    klass.new('1.1', code, message).tap do |response|
      allow(response).to receive(:body).and_return(body)
      headers.each { |key, value| response[key] = value }
    end
  end

  def success_response
    build_response(Net::HTTPOK, '200', 'OK', { model: 'm/x', usage: { prompt_tokens: 1 } }.to_json)
  end

  it 'retries a short 429 and succeeds' do
    calls = 0
    rate_limited = build_response(Net::HTTPTooManyRequests, '429', 'Too Many Requests',
                                  { error: { message: 'Provider rate limited' } }.to_json)
    allow_any_instance_of(Net::HTTP).to receive(:request) do
      calls += 1
      calls == 1 ? rate_limited : success_response
    end
    client = described_class.new(api_key: 'k', account_id: 9, role: 'chat')

    result = client.chat(model: 'm/x', messages: [])

    expect(result['model']).to eq('m/x')
    expect(calls).to eq(2)
  end

  it 'raises a structured RateLimitError for a long Retry-After without blocking inline' do
    calls = 0
    rate_limited = build_response(Net::HTTPTooManyRequests, '429', 'Too Many Requests',
                                  { error: { message: 'Provider rate limited' } }.to_json,
                                  'Retry-After' => '60')
    allow_any_instance_of(Net::HTTP).to receive(:request) { calls += 1; rate_limited }
    client = described_class.new(api_key: 'k', account_id: 9, role: 'chat')

    expect { client.chat(model: 'm/x', messages: []) }.to raise_error(Ai::OpenRouter::RateLimitError) do |error|
      expect(error.status).to eq(429)
      expect(error.retry_after).to eq(60.0)
      expect(error.message).to include('Provider rate limited')
      expect(error.body).to include('Provider rate limited')
    end
    expect(calls).to eq(1)
  end

  it 'does not retry a non-retryable 400 response' do
    calls = 0
    bad_request = build_response(Net::HTTPBadRequest, '400', 'Bad Request',
                                 { error: { message: 'Invalid model' } }.to_json)
    allow_any_instance_of(Net::HTTP).to receive(:request) { calls += 1; bad_request }
    client = described_class.new(api_key: 'k', account_id: 9, role: 'chat')
    allow(Rails.logger).to receive(:warn)

    expect { client.chat(model: 'bad/model', messages: []) }.to raise_error(Ai::OpenRouter::Error) do |error|
      expect(error).not_to be_a(Ai::OpenRouter::RateLimitError)
      expect(error.status).to eq(400)
    end
    expect(calls).to eq(1)
    expect(Rails.logger).to have_received(:warn).with(/role=chat .*status=400 .*Invalid model/).once
  end

  it 'sends an explicit embedding dimension when requested' do
    request_body = nil
    response = build_response(Net::HTTPOK, '200', 'OK',
                              { data: [{ embedding: Array.new(1024, 0.1) }], usage: { prompt_tokens: 1 } }.to_json)
    allow_any_instance_of(Net::HTTP).to receive(:request) do |_http, request|
      request_body = JSON.parse(request.body)
      response
    end
    client = described_class.new(api_key: 'k', account_id: 9, role: 'embedding')

    client.embeddings('qwen/qwen3-embedding-8b', ['document'], dimensions: 1024)

    expect(request_body).to include('dimensions' => 1024, 'model' => 'qwen/qwen3-embedding-8b')
  end
end