require 'rails_helper'

RSpec.describe Ai::SpokeMemory do
  let(:account_id) { 1 }
  let(:conversation_id) { 10 }
  let(:inbox_id) { 2 }
  let(:contact_inbox_id) { 3 }
  let(:memory) do
    described_class.new(
      account_id: account_id,
      conversation_id: conversation_id,
      inbox_id: inbox_id,
      contact_inbox_id: contact_inbox_id
    )
  end

  after do
    Redis::Alfred.delete(memory.key)
  end

  it 'uses the contact/inbox key and reuses the last record ID' do
    memory.remember(
      spoke: 'get__api_v1_items_item_id',
      params: { 'item_id' => 'item-123' },
      request: { method: 'GET' },
      response: { 'id' => 'item-123', 'price' => 3, 'name' => 'Item' },
      method: 'GET'
    )

    expect(memory.key).to eq('ai-spoke-memory:1:2:ci:3')
    expect(memory.required_ids(['item_id'])).to eq('item_id' => 'item-123')
    expect(memory.context_hint).to include('item-123')
  end

  it 'keeps different inboxes isolated' do
    other = described_class.new(account_id: account_id, conversation_id: 11, inbox_id: 9, contact_inbox_id: contact_inbox_id)
    memory.remember(
      spoke: 'get__api_v1_items_item_id',
      params: { 'item_id' => 'item-123' },
      request: { method: 'GET' },
      response: { 'id' => 'item-123' },
      method: 'GET'
    )

    expect(other.key).not_to eq(memory.key)
    expect(other.required_ids(['item_id'])).to eq({})
  ensure
    Redis::Alfred.delete(other.key) if other
  end

  it 'resets memory when the conversation changes' do
    memory.remember(
      spoke: 'get__api_v1_items_item_id',
      params: { 'item_id' => 'item-123' },
      request: { method: 'GET' },
      response: { 'id' => 'item-123' },
      method: 'GET'
    )
    next_conversation = described_class.new(
      account_id: account_id,
      conversation_id: 11,
      inbox_id: inbox_id,
      contact_inbox_id: contact_inbox_id
    )

    expect(next_conversation.required_ids(['item_id'])).to eq({})
    next_conversation.remember(
      spoke: 'get__api_v1_items_item_id',
      params: { 'item_id' => 'item-456' },
      request: { method: 'GET' },
      response: { 'id' => 'item-456' },
      method: 'GET'
    )

    expect(next_conversation.required_ids(['item_id'])).to eq('item_id' => 'item-456')
    expect(next_conversation.context_hint).not_to include('item-123')
  end

  it 'caps entities and events' do
    10.times do |index|
      memory.remember(
        spoke: 'get__api_v1_items_item_id',
        params: { 'item_id' => "item-#{index}" },
        request: { method: 'GET' },
        response: { 'id' => "item-#{index}" },
        method: 'GET'
      )
    end

    state = JSON.parse(Redis::Alfred.get(memory.key))
    expect(state['ents'].size).to eq(Ai::SpokeMemory::MAX_ENTITIES)
    expect(state['ev'].size).to eq(Ai::SpokeMemory::MAX_EVENTS)
  end

  it 'redacts sensitive request and response fields' do
    memory.remember(
      spoke: 'post__api_v1_items',
      params: { 'name' => 'Item', 'access_token' => 'secret-token' },
      request: { method: 'POST' },
      response: { 'id' => 'item-123', 'password' => 'secret-password', 'price' => 3 },
      method: 'POST'
    )

    raw = Redis::Alfred.get(memory.key)
    expect(raw).not_to include('secret-token', 'secret-password')
    expect(raw).to include('item-123')
  end

  it 'stores and clears a pending confirmation action' do
    action = { 'spoke' => 'patch__api_v1_items_item_id', 'method' => 'PATCH', 'params' => { 'price' => 3 } }

    expect(memory.store_pending_action(action)).to be(true)
    expect(memory.pending_action).to include('spoke' => 'patch__api_v1_items_item_id')
    expect(memory.clear_pending_action).to be(true)
    expect(memory.pending_action).to be_nil
  end

  it 'uses a stable playground session key' do
    first = described_class.new(account_id: account_id, conversation_id: 10, session_id: 'session-abc')
    second = described_class.new(account_id: account_id, conversation_id: 11, session_id: 'session-abc')

    expect(first.key).to eq('ai-spoke-memory:playground:1:session-abc')
    expect(second.key).to eq(first.key)
  ensure
    Redis::Alfred.delete(first.key) if first
  end

  it 'keeps working when Redis is unavailable' do
    allow(Redis::Alfred).to receive(:get).and_raise(Redis::CannotConnectError)
    allow(Redis::Alfred).to receive(:set).and_raise(Redis::CannotConnectError)

    expect(memory.context_hint).to eq('')
    expect(memory.required_ids(['item_id'])).to eq({})
    expect(memory.remember(spoke: 'get', params: {}, request: { method: 'GET' }, response: {}, method: 'GET')).to be(false)
  end
end
