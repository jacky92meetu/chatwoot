require 'rails_helper'

RSpec.describe Ai::SpokeDescriber do
  def default_placeholders
    %w[order_id note customer_phone OPENAPI_ORDER_TOKEN]
  end

  def default_preview
    '{"status":"shipped","data":{"estimated_delivery":"2026-12-15"}}'
  end

  def default_tool
    {
      name: 'order_lookup',
      method: 'GET',
      url: 'https://api.test/orders/{order_id}',
      description: 'Look up an order',
      body: '{"note":"{note}"}',
      required: ['order_id'],
      parameters: { 'region' => 'MY' },
      auth_placeholders: ['OPENAPI_ORDER_TOKEN']
    }
  end

  def build_describer(placeholders: default_placeholders, preview: default_preview, tool: {})
    described_class.new(
      account_id: 1,
      placeholders: placeholders,
      preview: preview,
      tool: default_tool.merge(tool)
    )
  end

  it 'describes each field with its purpose, limit and example' do
    prompt = build_describer.send(:system_prompt)

    expect(prompt).to include(
      'ai_intent_instruction (max 240 characters)',
      'ai_data_request_instruction (max 400 characters)',
      'ai_output_instruction (max 800 characters)',
      'starting with "Use when"',
      'Do not copy technical API documentation',
      'JSON only'
    )
  end

  it 'separates fixed, auto-provided, auth and customer inputs' do
    prompt = build_describer.send(:user_prompt)

    expect(prompt).to include(
      'Required values: order_id',
      'Optional customer inputs: note',
      'Fixed values (do not ask): region',
      'Auto-provided customer context (do not ask): customer_phone',
      'Auth placeholders (never mention or ask): OPENAPI_ORDER_TOKEN',
      'Available fields: status, data.estimated_delivery'
    )
    expect(prompt).not_to match(/Required values:.*OPENAPI_ORDER_TOKEN/)
    expect(prompt).not_to match(/Required values:.*customer_phone/)
  end

  it 'does not invent response fields when there is no verified response' do
    prompt = build_describer(preview: '').send(:user_prompt)

    expect(prompt).to include('There is no sample API response', 'Do not invent response field names')
  end

  it 'requests JSON output from the model' do
    describer = build_describer
    allow(Ai::HubConfig).to receive(:load).and_return(ai_tools_rag: { 'chatModel' => 'test-model' }, model_providers: {}, openrouter: {})
    allow(Ai::GapSettings).to receive(:for).and_return('model' => 'test-model')
    client = instance_double(Ai::OpenRouter)
    allow(Ai::LlmClients).to receive(:for).and_return(client)
    expect(client).to receive(:chat).with(hash_including(response_format: { type: 'json_object' })).and_return(
      'choices' => [{ 'message' => { 'content' => '{"ai_intent_instruction":"Use when a customer asks for an order."}' } }]
    )

    expect(describer.call['ai_intent_instruction']).to include('Use when')
  end

  it 'normalises generated text and keeps only the first intent sentence' do
    describer = build_describer
    suggestions = describer.send(
      :parse,
      <<~JSON
        ```json
        {
          "ai_intent_instruction": "Use this API to check order status. It is useful for delivery questions.",
          "ai_data_request_instruction": "Ask for the order ID.",
          "ai_output_instruction": "**Use** status and data.estimated_delivery."
        }
        ```
      JSON
    )

    expect(suggestions['ai_intent_instruction']).to eq('Use this API to check order status.')
    expect(suggestions['ai_output_instruction']).to eq('Use status and data.estimated_delivery.')
  end

  it 'leaves the data request empty when only optional customer input exists' do
    describer = build_describer(
      placeholders: %w[note customer_phone OPENAPI_ORDER_TOKEN],
      tool: { required: [], parameters: {}, auth_placeholders: ['OPENAPI_ORDER_TOKEN'] }
    )

    suggestions = describer.send(:parse, '{"ai_data_request_instruction":"Ask for the phone number."}')

    expect(suggestions).not_to have_key('ai_data_request_instruction')
  end

  it 'keeps the data request for optional inputs only when the API changes data' do
    tool = { required: [], parameters: { 'note' => '' }, auth_placeholders: [] }
    text = '{"ai_data_request_instruction":"Ask which note to set."}'

    patch = build_describer(placeholders: %w[note], tool: tool.merge(method: 'PATCH')).send(:parse, text)
    get = build_describer(placeholders: %w[note], tool: tool.merge(method: 'GET')).send(:parse, text)

    expect(patch['ai_data_request_instruction']).to eq('Ask which note to set.')
    expect(get).not_to have_key('ai_data_request_instruction')
  end

  it 'truncates generated text at a readable boundary' do
    describer = build_describer
    text = "Use when #{'word ' * 100}."
    suggestions = describer.send(:parse, JSON.generate('ai_intent_instruction' => text))

    expect(suggestions['ai_intent_instruction'].length).to be <= 240
    expect(suggestions['ai_intent_instruction']).to end_with('word')
  end
end
