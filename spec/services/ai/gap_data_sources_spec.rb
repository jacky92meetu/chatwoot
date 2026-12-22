require 'rails_helper'

RSpec.describe Ai::GapDataSources do
  let(:account) { create(:account) }
  let(:url) { 'https://example.com/jobs.json' }

  before do
    allow(described_class).to receive(:fetch_json).with(anything, account_id: account.id).and_return(nil)
    records = [{ 'title' => 'A', 'salary' => 5 }, { 'title' => 'B', 'salary' => 9 }]
    allow(described_class).to receive(:fetch_json).with(url, account_id: account.id).and_return('bytes' => 100, 'data' => records)
  end

  it 'samples a JSON URL source and ignores plain page sources' do
    config = { 'source_type' => 'url', 'url' => url, 'enabled' => true }
    AiToolsRagSource.create!(account: account, name: 'jobs', default_value: config, value: config, is_active: true)
    page = config.merge('url' => 'https://example.com/about')
    AiToolsRagSource.create!(account: account, name: 'about', default_value: page, value: page, is_active: true)

    samples = described_class.new(account.id).samples

    expect(samples.size).to eq(1)
    expect(samples.first).to include('url' => url, 'records' => 2, 'keys' => %w[title salary])
  end

  it 'uses the admin pasted URL even without a JSON hint' do
    expect(described_class.new(account.id, extra_url: url).samples.first['url']).to eq(url)
  end

  it 'drops placeholder query params for test fetches' do
    expect(described_class.without_placeholders('https://x.com/a.json?limit={limit}&k=1')).to eq('https://x.com/a.json?k=1')
  end
end
