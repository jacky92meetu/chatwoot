require 'rails_helper'

RSpec.describe Ai::GapAutoApprove do
  let(:account) { create(:account) }
  let(:analysis) do
    { 'fix_type' => 'add_faq', 'answer_found' => true, 'agent_evidence' => true, 'confidence' => 0.9,
      'faq_question' => 'What is RON?', 'faq_answer' => 'RON is fuel.' }
  end
  let(:gap) do
    AiToolsAiUnansweredQuery.create!(account: account, question: 'What is RON?', question_normalized: 'what is ron?',
                                 reason: 'model_no_answer', fix_status: 'ready', fix_auto: true, ai_analysis: analysis)
  end

  before do
    AiToolsAiIntentRule.where(account_id: account.id).delete_all
    allow(Ai::GapFeature).to receive(:auto_approve_active?).and_return(true)
    allow(Ai::GapFeature).to receive(:fix_enabled?).and_return(true)
  end

  it 'approves an agent-learned answer with enough confidence' do
    expect { expect(described_class.call(gap)).to be(true) }.to have_enqueued_job(Ai::GapFixIndexJob).with(gap.id)
    expect(gap.reload).to have_attributes(fix_status: 'approved', fix_auto_approved: true)
    expect(gap.status).to eq('open')
  end

  it 'leaves answers without agent evidence or enough confidence for review' do
    gap.update!(ai_analysis: analysis.merge('agent_evidence' => false))
    expect(described_class.call(gap)).to be(false)

    gap.update!(ai_analysis: analysis.merge('confidence' => 0.5))
    expect(described_class.call(gap)).to be(false)
    expect(gap.reload.fix_status).to eq('ready')
  end

  describe 'keyword rule fixes' do
    let(:draft) do
      { 'name' => 'sugar_glider_meal_sets', 'description' => 'Use when asking about meal sets.',
        'keywords' => %w[set meal\ plan], 'reply' => 'Use 2 High Ca + 1 High Ph.' }
    end
    let(:keyword_analysis) do
      { 'fix_type' => 'add_keyword_rule', 'answer_found' => true, 'agent_evidence' => false, 'confidence' => 0.9,
        'keyword_rule_draft' => draft }
    end

    before do
      gap.update!(ai_analysis: keyword_analysis)
      Ai::GapSettings.update!(account.id, 'autoFix' => true, 'autoApprove' => true)
    end

    it 'auto-approves a confident keyword rule fix' do
      expect { expect(described_class.call(gap)).to be(true) }
        .to have_enqueued_job(Ai::GapFixIndexJob).with(gap.id, index_faq: false, intent_rule: true)

      rule = AiToolsAiIntentRule.find_by!(account_id: account.id, name: 'sugar_glider_meal_sets')
      expect(rule.keywords).to contain_exactly('set', 'meal plan')
      expect(rule.reply).to eq('Use 2 High Ca + 1 High Ph.')
      expect(gap.reload).to have_attributes(fix_status: 'approved', fix_auto_approved: true, status: 'open')
    end

    it 'marks other open gaps covered by the approved keyword rule' do
      covered = AiToolsAiUnansweredQuery.create!(account: account, question: 'Show me 5 set', question_normalized: 'show me 5 set',
                                             reason: 'model_no_answer', status: 'open')
      unrelated = AiToolsAiUnansweredQuery.create!(account: account, question: 'Where is the office?',
                                               question_normalized: 'where is the office?', reason: 'model_no_answer',
                                               status: 'open')

      expect(described_class.call(gap)).to be(true)

      expect(covered.reload).to have_attributes(fix_status: 'approved', fix_auto_approved: true, status: 'resolved')
      expect(covered.ai_analysis).to include('covered_by_rule' => true, 'approved_rule' => 'sugar_glider_meal_sets',
                                             'covered_by_gap_id' => gap.id)
      expect(unrelated.reload.fix_status).to be_nil
    end

    it 'skips low-confidence drafts and ungrounded fixed replies' do
      gap.update!(ai_analysis: keyword_analysis.merge('confidence' => 0.5))
      expect(described_class.call(gap)).to be(false)

      gap.update!(ai_analysis: keyword_analysis.merge('answer_found' => false))
      expect(described_class.call(gap)).to be(false)
      expect(AiToolsAiIntentRule.where(account_id: account.id, name: 'sugar_glider_meal_sets')).to be_empty
    end

    it 'does not auto-approve a reply-less rule when content is missing' do
      gap.update!(ai_analysis: keyword_analysis.merge(
        'verdict' => 'content_missing', 'answer_found' => false,
        'keyword_rule_draft' => draft.except('reply')
      ))

      expect(described_class.call(gap)).to be(false)
      expect(gap.reload.fix_status).to eq('ready')
      expect(AiToolsAiIntentRule.where(account_id: account.id, name: 'sugar_glider_meal_sets')).to be_empty
    end

    it 'combines similar keyword-rule drafts into one rule and clears the fixed reply' do
      expect(described_class.call(gap)).to be(true)
      second = gap.dup.tap do |row|
        row.assign_attributes(question: 'Show me meal ratios', question_normalized: 'show me meal ratios',
                              fix_status: 'ready', fix_auto: true, fix_auto_approved: false,
                              ai_analysis: keyword_analysis.merge('keyword_rule_draft' => {
                                                                    'name' => 'sugar_glider_ratio_meal_rules',
                                                                    'description' => 'Use when asking about meal ratios.',
                                                                    'keywords' => ['ratio', 'high calcium'],
                                                                    'reply' => 'Use 2 High Ca + 1 High Ph daily.'
                                                                  }))
      end
      second.save!

      expect(described_class.call(second)).to be(true)

      rules = AiToolsAiIntentRule.where(account_id: account.id).where("name LIKE 'sugar_glider_%'")
      expect(rules.count).to eq(1)
      expect(rules.first.keywords).to include('set', 'meal plan', 'ratio', 'high calcium')
      expect(rules.first.reply).to be_blank
      expect(rules.first.description).to include('meal sets', 'meal ratios')
    end
  end

  it 'does nothing when auto approve is off or the daily cap is reached' do
    allow(Ai::GapFeature).to receive(:auto_approve_active?).and_return(false)
    expect(described_class.call(gap)).to be(false)

    allow(Ai::GapFeature).to receive(:auto_approve_active?).and_return(true)
    allow(Ai::GapSettings).to receive(:for).and_return('autoApproveMaxPerDay' => 1, 'autoApproveMinConfidence' => 80)
    AiToolsAiUnansweredQuery.create!(account: account, question: 'Z', question_normalized: 'z', reason: 'no_context',
                                 fix_auto_approved: true, fix_approved_at: 1.hour.ago)
    expect(described_class.call(gap)).to be(false)
  end
end
