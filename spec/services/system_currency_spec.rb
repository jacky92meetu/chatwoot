require 'rails_helper'

RSpec.describe SystemCurrency do
  let(:rate_url) { 'https://api.frankfurter.dev/v1/latest?base=USD&symbols=MYR' }

  around { |example| with_modified_env(SYSTEM_CURRENCY: 'MYR', USD_EXCHANGE_RATE: '4.2') { example.run } }

  it 'converts and formats USD amounts with the fetched rate' do
    stub_request(:get, rate_url).to_return(status: 200, body: { rates: { MYR: 4.0 } }.to_json,
                                           headers: { 'Content-Type' => 'application/json' })

    expect(described_class.format_usd(1.5, precision: 2)).to eq('RM6.00')
    expect(described_class.format(1234.5)).to eq('RM1,234.50')
    expect(described_class.format(5, currency: 'USD')).to eq('$5.00')
  end

  it 'uses the ENV rate when the rate service fails' do
    stub_request(:get, rate_url).to_return(status: 500)

    expect(described_class.usd_rate).to eq(4.2)
  end

  it 'calculates provider costs in the system currency and keeps the package price' do
    calc = Ai::CostCalculator.new({ 'price' => '50', 'input_price' => '2' }, usd_rate: 4.0)

    expect(calc.inputs).to include('price' => 50.0, 'input_price' => 2.0, 'output_price' => 2.4)
    expect(Ai::CostCalculator.from_saved({ 'price' => 50, 'input_price' => 0.5 }, usd_rate: 4.0))
      .to eq('price' => 50, 'input_price' => 2.0)
  end
end
