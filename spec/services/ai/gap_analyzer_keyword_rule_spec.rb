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
      'keywords' => ['baby sugar glider']
    )
    expect(result['keyword_rule_draft']).not_to have_key('reply')
  end

  it 'does not suggest a keyword rule when content is missing and no answer was found' do
    result = analyze(
      { 'verdict' => 'content_missing', 'answer_found' => false, 'fix_type' => 'add_keyword_rule',
        'keyword_rule_draft' => { 'keywords' => ['apa itu mwd', 'measurement while drilling'] } },
      { 'docs_count' => 1, 'evidence' => [{ 'content' => 'MWD appears in a feeding guide.' }] }
    )

    expect(result['fix_type']).to eq('none')
    expect(result).not_to have_key('keyword_rule_draft')
    expect(result).to include('needs_fact' => true)
    expect(result['admin_notes']).to include('manual fix box')
  end

  it 'keeps only keywords found in the question or retrieved evidence' do
    result = analyze(
      { 'fix_type' => 'add_keyword_rule',
        'keyword_rule_draft' => { 'keywords' => ['baby sugar glider', 'measurement while drilling', 'joey'] } },
      { 'docs_count' => 1, 'evidence' => [{ 'content' => 'A baby sugar glider is also called a joey.' }] }
    )

    expect(result.dig('keyword_rule_draft', 'keywords')).to contain_exactly('baby sugar glider', 'joey')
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
    rule = AiToolsAiIntentRule.create!(account: other, name: 'other_glider', keywords: ['baby sugar glider'])
    invalid = analyze('fix_type' => 'add_keyword_rule',
                      'keyword_rule_draft' => { 'target_rule_id' => rule.id, 'keywords' => ['baby sugar glider'] })
    expect(invalid['fix_type']).to eq('add_keyword_rule')
    expect(invalid['keyword_rule_draft']['keywords']).to eq(['baby sugar glider'])

    own = AiToolsAiIntentRule.create!(account: account, name: 'glider_care', keywords: ['baby sugar glider'])
    empty = analyze('fix_type' => 'add_keyword_rule',
                    'keyword_rule_draft' => { 'target_rule_id' => own.id, 'keywords' => ['baby sugar glider'] })
    expect(empty['fix_type']).to eq('none')
    expect(empty).not_to have_key('keyword_rule_draft')
  end

  it 'builds a keyword rule draft from the question and search aliases when the model returns none' do
    result = analyze(
      { 'fix_type' => 'add_faq', 'keyword_rule_draft' => nil },
      { 'docs_count' => 10, 'query_expansions' => ['baby sugar glider joey feeding', 'sugar glider joey diet'],
        'evidence' => [{ 'content' => 'A baby sugar glider joey needs a balanced diet.' }] }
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

  it 'recommends the FAQ when an answer was found and drops filler-only keywords' do
    result = analyze(
      { 'fix_type' => 'add_keyword_rule', 'answer_found' => true, 'faq_answer' => 'MWD is Modified Wombaroo Diet.',
        'keyword_rule_draft' => { 'keywords' => ['apa itu mwd', 'dari', 'mwd'] } },
      { 'docs_count' => 1, 'evidence' => [{ 'content' => 'MWD dari Wombaroo. apa itu mwd' }] }
    )

    expect(result['fix_type']).to eq('add_faq')
    expect(result.dig('keyword_rule_draft', 'keywords')).to include('apa itu mwd', 'mwd')
    expect(result.dig('keyword_rule_draft', 'keywords')).not_to include('dari')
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
