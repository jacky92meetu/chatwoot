require 'rails_helper'

RSpec.describe AiToolsAiIntentRule do
  let(:account) { create(:account) }

  before do
    AiToolsHubConfig.where(account_id: account.id, config_type: 'intent').delete_all
    described_class.where(account_id: account.id).delete_all
  end

  it 'normalizes keywords: trims, lowercases, drops blanks and duplicates' do
    rule = described_class.create!(account: account, name: 'pricing', keywords: [' Price ', 'price', '', 'How Much'])

    expect(rule.keywords).to eq(['price', 'how much'])
  end

  it 'rejects names that are not lowercase letters and underscores' do
    expect(described_class.new(account: account, name: 'Bad Name')).not_to be_valid
  end

  it 'rejects a name already used by a built-in hub intent' do
    AiToolsHubConfig.create!(account_id: account.id, config_type: 'intent', name: 'greeting',
                         default_value: { 'name' => 'greeting', 'type' => 'intent', 'direct' => true })

    rule = described_class.new(account: account, name: 'greeting')

    expect(rule).not_to be_valid
    expect(rule.errors[:name]).to include('is already used by a built-in intent')
  end

  it 'rejects over-long keywords' do
    expect(described_class.new(account: account, name: 'x', keywords: ['a' * 101])).not_to be_valid
  end

  it 'answers directly with its reply when one is set' do
    rule = described_class.new(account: account, name: 'hours', keywords: ['open'], reply: ' We open 9-5. ')
    rule.valid?

    expect(rule.to_router_intent).to include('direct' => true, 'directReply' => 'We open 9-5.')
    expect(described_class.new(name: 'x', keywords: []).to_router_intent).not_to include('direct')
  end
  it 'clears the account QA cache when a rule changes' do
    expect(Ai::QaCache).to receive(:clear!).with(account.id).at_least(:once)

    described_class.create!(account: account, name: 'pay', keywords: ['salary'])
  end
end
