require 'rails_helper'

RSpec.describe Ai::GapKeywordRuleMatcher do
  let(:account) { create(:account) }
  let(:rule) do
    N8nAiIntentRule.create!(account_id: account.id, name: 'sugar_glider_meal_sets',
                            description: 'Use when asking about sugar glider meal sets.',
                            keywords: %w[set meal\ plan], reply: 'Old fixed reply')
  end
  let(:draft) do
    { 'name' => 'sugar_glider_ratio_meal_rules', 'description' => 'Use when asking about sugar glider meal ratios.',
      'keywords' => %w[ratio high\ calcium], 'reply' => 'New fixed reply' }
  end

  before { N8nAiIntentRule.where(account_id: account.id).delete_all }

  it 'finds a rule with a similar name when LLM similarity is off' do
    rule
    expect(described_class.new(account.id).find(draft)).to eq(rule)
  end

  it 'does not match an unrelated rule' do
    N8nAiIntentRule.create!(account_id: account.id, name: 'unrelated_office_contact', description: 'Office phone and email.',
                            keywords: %w[phone email])
    expect(described_class.new(account.id).find(draft)).to be_nil
  end

  it 'merges keywords and description and clears the fixed reply' do
    matcher = described_class.new(account.id)
    matcher.merge!(rule, draft)

    rule.reload
    expect(rule.keywords).to contain_exactly('set', 'meal plan', 'ratio', 'high calcium')
    expect(rule.description).to include('meal sets', 'meal ratios')
    expect(rule.reply).to be_blank
  end

  describe 'LLM similarity' do
    let(:client) { instance_double(Ai::OpenRouter) }

    before do
      Ai::GapSettings.update!(account.id, 'llmKeywordRuleSimilarity' => true, 'model' => 'gap/model')
      allow(Ai::HubConfig).to receive(:load).and_return({ n8n_rag: { 'chatModel' => 'gap/model' } })
      allow(Ai::LlmClients).to receive(:for).and_return(client)
    end

    it 'uses the rule id chosen by the LLM' do
      other = N8nAiIntentRule.create!(account_id: account.id, name: 'random_topic', description: 'Something else.',
                                      keywords: %w[random])
      rule
      allow(client).to receive(:chat).and_return({ 'choices' => [{ 'message' => { 'content' => "{\"rule_id\": #{rule.id}}" } }] })

      expect(described_class.new(account.id).find(draft)).to eq(rule)
      expect(described_class.new(account.id).find(draft)).not_to eq(other)
    end

    it 'falls back to deterministic matching when the LLM response is invalid' do
      rule
      allow(client).to receive(:chat).and_return({ 'choices' => [{ 'message' => { 'content' => 'not json' } }] })

      expect(described_class.new(account.id).find(draft)).to eq(rule)
    end
  end
end
