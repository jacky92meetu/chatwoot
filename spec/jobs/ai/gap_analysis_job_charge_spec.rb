require 'rails_helper'

RSpec.describe Ai::GapAnalysisJob, 'repeat analysis charging' do
  let(:account) { create(:account) }
  let(:record) do
    AiToolsAiUnansweredQuery.create!(account: account, question: 'q', question_normalized: 'q', reason: 'no_docs',
                                 fix_status: 'queued', fix_credits_charged: 1, analysis_cost_usd: 0.001)
  end

  before do
    allow(Ai::GapFeature).to receive(:fix_enabled?).and_return(true)
    allow(AiTools::AiQuota).to receive(:active?).and_return(true)
    allow(AiTools::AiQuota).to receive(:status).and_return({ unlimited: true })
    allow(AiTools::AiQuota).to receive(:consume!).and_return({ ok: true })
    Ai::ActionCharges.update!(account.id, 'gap_suggest' => 1)
    allow_any_instance_of(Ai::GapAnalyzer).to receive(:call).and_return('faq_answer' => 'A', 'cost_usd' => 0.002) # rubocop:disable RSpec/AnyInstance
  end

  it 'charges every analysis click without adding it to approval credits' do
    described_class.perform_now(record.id)

    expect(AiTools::AiQuota).to have_received(:consume!).once
    expect(record.reload.fix_credits_charged).to eq(1)
    expect(record.analysis_cost_usd.to_f).to be_within(0.00001).of(0.003)
  end
end
