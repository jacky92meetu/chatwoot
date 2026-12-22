require 'rails_helper'

RSpec.describe AiTools::SpokeRequest do
  let(:template) do
    "curl -X POST https://api.test/items -d '{\"name\": \"{name}\", \"description\": \"{description}\", " \
      "\"price\": {price}, \"active\": {active}, \"phone\": \"{phone}\"}'"
  end

  it 'drops body members whose placeholder has no value so the JSON stays valid' do
    request = described_class.build(template, 'name' => 'Item', 'phone' => '+60123')

    expect(JSON.parse(request[:body])).to eq('name' => 'Item', 'phone' => '+60123')
  end

  it 'keeps typed values for the placeholders that are filled' do
    request = described_class.build(template, 'name' => 'Item', 'description' => 'd', 'price' => '12.5', 'active' => 'true', 'phone' => '1')

    expect(JSON.parse(request[:body])).to eq('name' => 'Item', 'description' => 'd', 'price' => 12.5, 'active' => true, 'phone' => '1')
  end
end
