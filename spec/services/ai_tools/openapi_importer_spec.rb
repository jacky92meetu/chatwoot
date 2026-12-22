require 'rails_helper'

RSpec.describe AiTools::OpenapiImporter do
  let(:account) { create(:account) }
  let(:import) do
    AiToolsSpokeImport.create!(account: account, name: 'test-api', url: 'https://api.test/openapi.json', spec_type: 'openapi')
  end
  let(:importer) { described_class.new(import) }
  let(:operation_data) do
    {
      name: 'lookup', description: 'Look up an order', method: 'GET', url: 'https://api.test/items',
      headers: {}, body: nil, instruction: 'Ask for the order ID.', output_instruction: 'Reply with the order status.'
    }
  end

  before do
    allow(AiTools::SpokeUrlGuard).to receive(:allowed?).and_return(true)
    allow(AiTools::SpokeUrlGuard).to receive(:template_error).and_return(nil)
  end
  let(:spec) do
    {
      'parameters' => {
        'Phone' => { 'name' => 'phone_number', 'in' => 'query', 'required' => true, 'type' => 'string' },
        'ApiKey' => { 'name' => 'X_API_KEY', 'in' => 'header', 'required' => true, 'type' => 'string' }
      }
    }
  end
  let(:operation) { { 'operationId' => 'lookup', 'responses' => {} } }
  let(:path_item) do
    {
      'parameters' => [
        { '$ref' => '#/parameters/Phone' },
        { '$ref' => '#/parameters/ApiKey' }
      ]
    }
  end

  describe '#preview' do
    let(:document) do
      {
        'openapi' => '3.0.0', 'info' => { 'title' => 'Orders API' },
        'paths' => { '/items' => { 'get' => { 'operationId' => 'lookup', 'responses' => {} } } },
        'components' => { 'securitySchemes' => { 'key' => { 'type' => 'apiKey', 'in' => 'header', 'name' => 'X-Key' } } }
      }
    end

    it 'returns the title, type, operation count and detected auth' do
      allow(importer).to receive(:fetch).and_return(document.to_json)

      expect(importer.preview).to include(
        title: 'Orders API', spec_type: 'openapi', operation_count: 1,
        auth: { auth_type: 'header', auth_name: 'X-Key', auth_prefix: '', scheme_name: 'key' }
      )
    end

    it 'maps bearer schemes to an Authorization header and returns nil auth when absent' do
      document['components']['securitySchemes'] = { 'b' => { 'type' => 'http', 'scheme' => 'bearer' } }
      allow(importer).to receive(:fetch).and_return(document.to_json)
      expect(importer.preview[:auth]).to include(auth_name: 'Authorization', auth_prefix: 'Bearer')

      document.delete('components')
      allow(importer).to receive(:fetch).and_return(document.to_json)
      expect(importer.preview[:auth]).to be_nil
    end
  end

  it 'preserves an admin destructive flag on re-sync' do
    spoke = importer.send(:upsert_operation, operation_data.merge(destructive: true))
    expect(spoke.is_destructive).to be(true)

    importer.send(:upsert_operation, operation_data.merge(destructive: false))
    expect(spoke.reload.is_destructive).to be(true)
  end

  it 'honors the x-destructive extension on non-DELETE operations' do
    result = importer.send(:build_operation, spec, 'https://api.test', '/items/{id}/remove', 'post', operation.merge('x-destructive' => true), path_item)

    expect(result[:destructive]).to be(true)
  end

  it 'marks DELETE operations as destructive' do
    result = importer.send(:build_operation, spec, 'https://api.test', '/items/{id}', 'delete', operation, path_item)

    expect(result[:destructive]).to be(true)
  end

  it 'resolves local parameter references into the generated spoke template' do
    result = importer.send(:build_operation, spec, 'https://api.test', '/items', 'get', operation, path_item)

    expect(result[:url]).to eq('https://api.test/items?phone_number={phone_number}')
    expect(result[:headers]).to include('X_API_KEY' => '{X_API_KEY}')
  end

  it 'injects a header token into every imported operation' do
    import.update!(auth_type: 'header', auth_name: 'Authorization', auth_prefix: 'Bearer',
                   auth_global_var_name: 'TEST_API_TOKEN')

    result = importer.send(:build_operation, spec, 'https://api.test', '/items', 'get', operation, path_item)

    expect(result[:headers]).to include('Authorization' => 'Bearer {TEST_API_TOKEN}')
  end

  it 'adds the auth header only to operations that require it when the document declares security' do
    import.update!(auth_type: 'header', auth_name: 'Authorization', auth_prefix: 'Bearer',
                   auth_global_var_name: 'TEST_API_TOKEN')
    secured = spec.merge('security' => [{ 'bearer' => [] }])
    public_op = operation.merge('security' => [])

    with_auth = importer.send(:build_operation, secured, 'https://api.test', '/items', 'get', operation, path_item)
    without_auth = importer.send(:build_operation, secured, 'https://api.test', '/open', 'get', public_op, path_item)

    expect(with_auth[:headers]).to include('Authorization' => 'Bearer {TEST_API_TOKEN}')
    expect(without_auth[:headers]).not_to have_key('Authorization')
  end

  it 'removes header parameters from the Required line of an existing instruction on sync' do
    record = AiToolsSpokeConfig.create!(account: account, name: 'lookup', api_template: 'curl https://api.test/items',
                                    import_id: import.id, ai_data_request_instruction:
                                    "Validate the API token\nRequired: X_API_KEY: Token from the dashboard.")
    importer.instance_variable_set(:@used_names, Set.new)
    importer.send(:upsert_operation, operation_data.merge(header_parameters: ['X_API_KEY']))

    expect(record.reload.ai_data_request_instruction).to eq('Validate the API token')
  end

  it 'injects a query token and replaces a matching required parameter' do
    import.update!(auth_type: 'query', auth_name: 'phone_number', auth_global_var_name: 'TEST_API_TOKEN')

    result = importer.send(:build_operation, spec, 'https://api.test', '/items', 'get', operation, path_item)

    expect(result[:url]).to eq('https://api.test/items?phone_number={TEST_API_TOKEN}')
  end

  it 'uses the configured body template for body authentication' do
    import.update!(auth_type: 'body', auth_body_template: '{"token":"{TEST_API_TOKEN}","data":{data}}',
                   auth_global_var_name: 'TEST_API_TOKEN')
    operation_with_body = operation.merge('requestBody' => { 'content' => {} })

    result = importer.send(:build_operation, spec, 'https://api.test', '/items', 'post', operation_with_body, {})

    expect(result[:body]).to eq('{"token":"{TEST_API_TOKEN}","data":{data}}')
    expect(result[:headers]).to include('Content-Type' => 'application/json')
  end

  it 'expands a Swagger 2 body $ref schema into body field placeholders' do
    swagger = { 'definitions' => { 'ItemInput' => {
      'required' => ['name'],
      'properties' => { 'name' => { 'type' => 'string' }, 'price' => { 'type' => 'number' } }
    } } }
    post_operation = operation.merge('parameters' => [
                                       { 'name' => 'body', 'in' => 'body', 'required' => true,
                                         'schema' => { '$ref' => '#/definitions/ItemInput' } }
                                     ])

    result = importer.send(:build_operation, swagger, 'https://api.test', '/items', 'post', post_operation, {})

    expect(result[:body]).to eq("{\n  \"name\": \"{name}\",\n  \"price\": {price}\n}")
    expect(result[:optional_body_fields]).to eq(['price'])
    expect(result[:instruction]).to include('Required: name')
  end

  it 'keeps header placeholders out of parameters and leaves the import status unchanged on sync' do
    import.update!(is_active: false)
    spoke = importer.send(:upsert_operation, operation_data.merge(
                                              url: 'https://api.test/items?phone_number={phone_number}',
                                              headers: { 'X_API_KEY' => '{X_API_KEY}' }
                                            ))

    expect(spoke.parameters).to eq('phone_number' => '')
    expect(AiTools::SpokeTemplate.parse(spoke.api_template)[:headers]).to include('X_API_KEY' => '{X_API_KEY}')
    allow(importer).to receive_messages(load_spec: {}, parse_operations: [operation_data])
    importer.sync!
    expect(import.reload.is_active).to be(false)
  end

  it 'keeps the status of existing APIs on sync and activates new ones' do
    spoke = importer.send(:upsert_operation, operation_data)
    expect(spoke.is_active).to be(true)

    spoke.update!(is_active: false)
    expect(importer.send(:upsert_operation, operation_data).reload.is_active).to be(false)
  end

  it 'seeds AI instructions on creation and keeps admin edits on later syncs' do
    spoke = importer.send(:upsert_operation, operation_data)

    expect(spoke).to have_attributes(
      description: 'Look up an order',
      ai_intent_instruction: 'Look up an order',
      ai_data_request_instruction: 'Ask for the order ID.',
      ai_output_instruction: 'Reply with the order status.'
    )

    spoke.update!(
      ai_intent_instruction: 'Admin intent',
      ai_data_request_instruction: 'Admin request',
      ai_output_instruction: 'Admin output'
    )
    importer.send(:upsert_operation, operation_data.merge(
                                      description: 'Updated description',
                                      instruction: 'Updated request',
                                      output_instruction: 'Updated output'
                                    ))

    expect(spoke.reload).to have_attributes(
      description: 'Updated description',
      ai_intent_instruction: 'Admin intent',
      ai_data_request_instruction: 'Admin request',
      ai_output_instruction: 'Admin output'
    )
  end
end
