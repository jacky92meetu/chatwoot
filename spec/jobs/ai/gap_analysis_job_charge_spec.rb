require 'rails_helper'

RSpec.describe Ai::GapAnalysisJob, 'repeat analysis charging' do
  let(:account) { create(:account) }
  let(:record) do
    N8nAiUnansweredQuery.create!(account: account, question: 'q', question_normalized: 'q', reason: 'no_docs',
                                 fix_status: 'queued', fix_credits_charged: 1, analysis_cost_usd: 0.001)
  end

  before do
    allow(Ai::GapFeature).to receive(:fix_enabled?).and_return(true)
    allow(N8n::AiQuota).to receive(:active?).and_return(true)
    allow(N8n::AiQuota).to receive(:status).and_return({ unlimited: true })
    allow(N8n::AiQuota).to receive(:consume!).and_return({ ok: true })
    Ai::GapSettings.update!(account.id, 'approveChargeCredits' => 1)
    allow_any_instance_of(Ai::GapAnalyzer).to receive(:call).and_return('faq_answer' => 'A', 'cost_usd' => 0.002) # rubocop:disable RSpec/AnyInstance
  end

  it 'charges every analysis that returns a suggestion and accumulates the total' do
    described_class.perform_now(record.id)

    expect(N8n::AiQuota).to have_received(:consume!).once
    expect(record.reload.fix_credits_charged).to eq(2)
    expect(record.analysis_cost_usd.to_f).to be_within(0.00001).of(0.003)
  end
end
