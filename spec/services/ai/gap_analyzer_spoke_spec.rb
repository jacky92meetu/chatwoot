require 'rails_helper'

RSpec.describe Ai::GapAnalyzer do
  let(:account) { create(:account) }
  let(:query) do
    N8nAiUnansweredQuery.create!(account: account, question: 'top 3 jobs', question_normalized: 'top 3 jobs', reason: 'no_context')
  end
  let(:analyzer) { described_class.new(query, settings: {}) }
  let(:source) { { 'url' => 'https://example.com/jobs.json', 'bytes' => 100, 'records' => 2, 'keys' => ['title'], 'sample' => '[]' } }
  let(:raw) do
    { 'fix_type' => 'create_spoke', 'spoke_name' => 'Top Jobs!', 'spoke_url' => 'https://example.com/jobs.json?limit={limit}',
      'spoke_description' => 'Lists jobs', 'spoke_output_instruction' => 'One job per line' }
  end

  before { analyzer.instance_variable_set(:@sources, [source]) }

  def apply(raw_hash)
    analyzer.send(:apply_spoke, analyzer.send(:normalize, raw_hash), raw_hash)
  end

  it 'keeps a draft whose URL matches a fetched data source and cleans the name' do
    draft = apply(raw)['spoke_draft']

    expect(draft).to include('name' => 'top_jobs', 'url' => 'https://example.com/jobs.json?limit={limit}', 'payload_warning' => false)
  end

  it 'drops the draft when the URL was not one of the fetched sources' do
    result = apply(raw.merge('spoke_url' => 'https://evil.example/data.json'))

    expect(result['fix_type']).to eq('none')
    expect(result).not_to have_key('spoke_draft')
  end
end
