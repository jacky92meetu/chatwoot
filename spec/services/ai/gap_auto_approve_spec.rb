require 'rails_helper'

RSpec.describe Ai::GapAutoApprove do
  let(:account) { create(:account) }
  let(:analysis) do
    { 'fix_type' => 'add_faq', 'answer_found' => true, 'agent_evidence' => true, 'confidence' => 0.9,
      'faq_question' => 'What is RON?', 'faq_answer' => 'RON is fuel.' }
  end
  let(:gap) do
    N8nAiUnansweredQuery.create!(account: account, question: 'What is RON?', question_normalized: 'what is ron?',
                                 reason: 'model_no_answer', fix_status: 'ready', fix_auto: true, ai_analysis: analysis)
  end

  before do
    allow(Ai::GapFeature).to receive(:auto_approve_active?).and_return(true)
    allow(Ai::GapFeature).to receive(:fix_enabled?).and_return(true)
  end

  it 'approves an agent-learned answer with enough confidence' do
    expect(described_class.call(gap)).to be(true)
    expect(gap.reload).to have_attributes(fix_status: 'approved', fix_auto_approved: true)
  end

  it 'leaves answers without agent evidence or enough confidence for review' do
    gap.update!(ai_analysis: analysis.merge('agent_evidence' => false))
    expect(described_class.call(gap)).to be(false)

    gap.update!(ai_analysis: analysis.merge('confidence' => 0.5))
    expect(described_class.call(gap)).to be(false)
    expect(gap.reload.fix_status).to eq('ready')
  end

  it 'does nothing when auto approve is off or the daily cap is reached' do
    allow(Ai::GapFeature).to receive(:auto_approve_active?).and_return(false)
    expect(described_class.call(gap)).to be(false)

    allow(Ai::GapFeature).to receive(:auto_approve_active?).and_return(true)
    allow(Ai::GapSettings).to receive(:for).and_return('autoApproveMaxPerDay' => 1, 'autoApproveMinConfidence' => 80)
    N8nAiUnansweredQuery.create!(account: account, question: 'Z', question_normalized: 'z', reason: 'no_context',
                                 fix_auto_approved: true, fix_approved_at: 1.hour.ago)
    expect(described_class.call(gap)).to be(false)
  end
end
