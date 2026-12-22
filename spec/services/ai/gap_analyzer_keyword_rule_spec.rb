require 'rails_helper'

RSpec.describe Ai::GapAnalyzer do
  let(:account) { create(:account) }
  let(:query) do
    AiToolsAiUnansweredQuery.create!(account: account, question: 'how to feed baby sugar glider',
                                 question_normalized: 'how to feed baby sugar glider', reason: 'no_context')
  end
  let(:analyzer) { described_class.new(query, settings: {}) }

  def analyze(raw, diagnostics = nil)
    analyzer.send(:apply_keyword_rule, analyzer.send(:normalize, raw), diagnostics)
  end

  it 'normalizes keyword rule drafts and keeps a grounded reply optional' do
    result = analyze(
      'fix_type' => 'add_keyword_rule',
      'keyword_rule_draft' => {
        'name' => 'Baby Sugar Glider!',
        'description' => 'When a customer asks about baby sugar gliders.',
        'keywords' => [' Baby Sugar Glider ', 'joey', 'joey', ''],
        'reply' => ''
      }
    )

    expect(result['fix_type']).to eq('add_keyword_rule')
    expect(result['keyword_rule_draft']).to include(
      'name' => 'baby_sugar_glider',
      'description' => 'When a customer asks about baby sugar gliders.',
      'keywords' => ['baby sugar glider', 'joey']
    )
    expect(result['keyword_rule_draft']).not_to have_key('reply')
  end

  it 'extends an existing rule and drops keywords it already has' do
    rule = AiToolsAiIntentRule.create!(account: account, name: 'joey_care', keywords: ['joey'], reply: 'Feed a joey.')

    result = analyze(
      'fix_type' => 'add_keyword_rule',
      'keyword_rule_draft' => {
        'target_rule_id' => rule.id,
        'keywords' => ['joey', 'baby sugar glider']
      }
    )

    expect(result['keyword_rule_draft']).to include(
      'target_rule_id' => rule.id,
      'target_rule_name' => 'joey_care',
      'keywords' => ['baby sugar glider']
    )
  end

  it 'drops the draft when the target rule is not on this account or has every keyword' do
    other = create(:account)
    rule = AiToolsAiIntentRule.create!(account: other, name: 'other_joey', keywords: ['joey'])
    invalid = analyze('fix_type' => 'add_keyword_rule',
                      'keyword_rule_draft' => { 'target_rule_id' => rule.id, 'keywords' => ['joey'] })
    expect(invalid['fix_type']).to eq('add_keyword_rule')
    expect(invalid['keyword_rule_draft']['keywords']).to eq(['joey'])

    own = AiToolsAiIntentRule.create!(account: account, name: 'joey_care', keywords: ['joey'])
    empty = analyze('fix_type' => 'add_keyword_rule',
                    'keyword_rule_draft' => { 'target_rule_id' => own.id, 'keywords' => ['joey'] })
    expect(empty['fix_type']).to eq('none')
    expect(empty).not_to have_key('keyword_rule_draft')
  end

  it 'builds a keyword rule draft from the question and search aliases when the model returns none' do
    result = analyze(
      { 'fix_type' => 'add_faq', 'keyword_rule_draft' => nil },
      { 'docs_count' => 10, 'query_expansions' => ['baby sugar glider joey feeding', 'sugar glider joey diet'] }
    )

    expect(result['keyword_rule_draft']).to include(
      'name' => 'baby_sugar_glider',
      'keywords' => ['baby sugar glider', 'sugar glider joey', 'joey']
    )
  end

  it 'does not build a fallback keyword rule when no documents are indexed' do
    result = analyze({ 'fix_type' => 'add_keyword_rule', 'keyword_rule_draft' => nil },
                     { 'docs_count' => 0, 'query_expansions' => ['sugar glider joey'] })

    expect(result['fix_type']).to eq('none')
    expect(result).not_to have_key('keyword_rule_draft')
  end

  it 'includes existing keyword rules in the analysis prompt' do
    AiToolsAiIntentRule.create!(account: account, name: 'joey_care', keywords: ['joey'], description: 'Care for baby sugar gliders')

    messages = analyzer.send(:analysis_messages, {
                               'hint' => 'retrieval_miss', 'top_k' => 4, 'docs_count' => 1,
                               'evidence' => [], 'query_expansions' => ['sugar glider joey']
                             })

    expect(messages.last[:content]).to include('EXISTING_KEYWORD_RULES:')
    expect(messages.last[:content]).to include('name=joey_care keywords=joey')
    expect(described_class::SYSTEM_PROMPT).to include('keyword_rule_draft')
  end
end
