require 'rails_helper'

RSpec.describe Ai::GapRuleCoverage do
  let(:account) { create(:account) }
  before { AiToolsAiIntentRule.where(account_id: account.id).delete_all }

  let!(:rule) do
    AiToolsAiIntentRule.create!(account_id: account.id, name: 'meal_sets', description: 'Meal sets',
                            keywords: ['5 set', 'meal plan'])
  end

  it 'matches whole-word keywords case-insensitively' do
    expect(described_class.keyword_match?('Show me 5 set', '5 set')).to be(true)
    expect(described_class.keyword_match?('Show me 5 sets', '5 set')).to be(false)
  end

  it 'returns the matching rule and keywords' do
    found, hits = described_class.rule_for(account.id, 'How much for a meal plan?')

    expect(found).to eq(rule)
    expect(hits).to eq(['meal plan'])
    expect(described_class.rule_for(account.id, 'Where is the office?')).to be_nil
  end
end
