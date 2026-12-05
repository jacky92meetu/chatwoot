require 'rails_helper'

RSpec.describe Ai::GapAnalysisJob do
  let(:account) { create(:account) }
  let(:record) do
    N8nAiUnansweredQuery.create!(account: account, question: 'What is RON?', question_normalized: 'what is ron?',
                                 reason: 'model_no_answer', fix_status: 'queued')
  end
  let(:analyzer) { instance_double(Ai::GapAnalyzer) }

  before { allow(Ai::GapAnalyzer).to receive(:new).and_return(analyzer) }

  it 'stores the suggested fix for review' do
    allow(analyzer).to receive(:call).and_return('verdict' => 'content_missing', 'faq_answer' => '', 'cost_usd' => 0.0004)

    described_class.perform_now(record.id)

    expect(record.reload).to have_attributes(fix_status: 'ready', analysis_cost_usd: BigDecimal('0.0004'))
    expect(record.ai_analysis['verdict']).to eq('content_missing')
  end

  it 'marks the gap failed instead of raising' do
    allow(analyzer).to receive(:call).and_raise('boom')

    expect { described_class.perform_now(record.id) }.not_to raise_error

    expect(record.reload.fix_status).to eq('failed')
    expect(record.ai_analysis['error']).to eq('boom')
  end

  it 'exits without analysing when auto-fix was switched off after queueing' do
    described_class.perform_now(record.id, true)

    expect(Ai::GapAnalyzer).not_to have_received(:new)
    expect(record.reload.fix_status).to be_nil
  end
end
