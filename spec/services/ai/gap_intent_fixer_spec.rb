require 'rails_helper'

RSpec.describe Ai::GapIntentFixer do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:query) do
    AiToolsAiUnansweredQuery.create!(
      account: account, question: 'apa itu mwd', question_normalized: 'apa itu mwd', reason: 'no_context',
      fix_status: 'ready',
      ai_analysis: { 'verdict' => 'content_missing', 'answer_found' => false, 'faq_answer' => '' }
    )
  end

  it 'rejects a rule-only fix when the analysis found no answer' do
    expect do
      described_class.new(query, user: user, keywords: ['mwd']).call
    end.to raise_error(described_class::Error, /Add an FAQ or provide a fixed reply/)

    expect(query.reload.fix_status).to eq('ready')
  end

  it 'queues a replay that includes the approved intent rule when a fixed reply is supplied' do
    expect do
      described_class.new(query, user: user, keywords: ['mwd'], reply: 'MWD means Modified Wombaroo Diet.').call
    end.to have_enqueued_job(Ai::GapFixIndexJob).with(query.id, index_faq: false, intent_rule: true)

    expect(query.reload.fix_status).to eq('approved')
    expect(AiToolsAiIntentRule.find_by!(account_id: account.id, name: 'mwd').reply)
      .to eq('MWD means Modified Wombaroo Diet.')
  end

  it 'saves a supplied fixed reply when extending an existing rule' do
    rule = AiToolsAiIntentRule.create!(account: account, name: 'mwd_definition', keywords: ['modified wombaroo diet'])

    described_class.new(
      query, user: user, keywords: ['mwd'], rule_id: rule.id, reply: 'MWD means Modified Wombaroo Diet.'
    ).call

    expect(rule.reload).to have_attributes(keywords: ['modified wombaroo diet', 'mwd'],
                                           reply: 'MWD means Modified Wombaroo Diet.')
  end
end
