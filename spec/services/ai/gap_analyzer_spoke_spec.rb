require 'rails_helper'

RSpec.describe Ai::GapAnalyzer do
  let(:account) { create(:account) }
  let(:query) do
    AiToolsAiUnansweredQuery.create!(account: account, question: 'top 3 jobs', question_normalized: 'top 3 jobs', reason: 'no_context')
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

  describe 'deep research trigger' do
    def deep?(analysis, settings = {})
      described_class.new(query, settings: settings).send(:deep_research?, analysis)
    end

    it 'runs automatically when the content exists but no answer was found' do
      expect(deep?({ 'answer_found' => false, 'verdict' => 'retrieval_miss' })).to be true
    end

    it 'stays off when the content is missing unless the setting is on' do
      expect(deep?({ 'answer_found' => false, 'verdict' => 'content_missing' })).to be false
      expect(deep?({ 'answer_found' => false, 'verdict' => 'content_missing' }, { 'deepResearch' => true })).to be true
    end

    it 'does not run when an answer or a spoke draft exists' do
      expect(deep?({ 'answer_found' => true, 'verdict' => 'retrieval_miss' })).to be false
      expect(deep?({ 'answer_found' => false, 'verdict' => 'retrieval_miss', 'spoke_draft' => { 'name' => 'x' } })).to be false
    end
  end

  describe 'deep research model resolution' do
    def resolver(provider_model: nil, legacy_model: nil)
      analyzer = described_class.new(query, settings: { 'deepModel' => legacy_model })
      analyzer.instance_variable_set(:@cfg, { model_providers: { 'deep' => { 'model' => provider_model } } })
      analyzer.instance_variable_set(:@model, 'chat/model')
      analyzer
    end

    it 'prefers the deep model-provider role' do
      expect(resolver(provider_model: 'provider/deep', legacy_model: 'legacy/deep').send(:deep_research_model))
        .to eq('provider/deep')
    end

    it 'falls back to the legacy gap setting and then the analysis model' do
      expect(resolver(legacy_model: 'legacy/deep').send(:deep_research_model)).to eq('legacy/deep')
      expect(resolver.send(:deep_research_model)).to eq('chat/model')
    end
  end

  it 'tells the model to write without technical terms' do
    expect(described_class::SYSTEM_PROMPT).to include('WRITING STYLE').and include('business owner')
  end
end
