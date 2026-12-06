require 'rails_helper'

RSpec.describe Ai::GapAutoFix do
  let(:account) { create(:account) }
  let(:record) do
    N8nAiUnansweredQuery.create!(account: account, question: 'What is RON?', question_normalized: 'what is ron?',
                                 reason: 'model_no_answer', outcome: 'fallback_reply')
  end

  it 'does nothing while auto-fix is off' do
    expect { described_class.enqueue(record) }.not_to have_enqueued_job(Ai::GapAnalysisJob)
    expect(record.reload.fix_status).to be_nil
  end

  it 'queues analysis for a new gap when auto-fix is on' do
    Ai::GapSettings.update!(account.id, 'autoFix' => true)

    expect { described_class.enqueue(record) }.to have_enqueued_job(Ai::GapAnalysisJob).with(record.id, true)
    expect(record.reload).to have_attributes(fix_status: 'queued', fix_auto: true)
  end

  it 'skips gaps that cannot be fixed with content and repeats of an already analysed question' do
    Ai::GapSettings.update!(account.id, 'autoFix' => true)
    record.update!(reason: 'llm_error')
    expect(described_class.enqueue(record)).to be(false)

    record.update!(reason: 'model_no_answer')
    N8nAiUnansweredQuery.create!(account: account, question: 'what is ron?', question_normalized: 'what is ron?',
                                 reason: 'no_context', fix_status: 'ready')
    expect(described_class.enqueue(record)).to be(false)
  end

  it 'respects the daily cap across manual and auto analyses' do
    Ai::GapSettings.update!(account.id, 'autoFix' => true, 'maxAnalysesPerDay' => 1)
    N8nAiUnansweredQuery.create!(account: account, question: 'Other', question_normalized: 'other', reason: 'no_context',
                                 fix_status: 'ready', fix_queued_at: 1.hour.ago)

    expect(described_class.enqueue(record)).to be(false)
  end
end
