require 'rails_helper'

RSpec.describe N8nAiUnansweredQuery, '#analysis_allowed?' do
  let(:account) { create(:account) }
  let(:record) do
    described_class.create!(account: account, question: 'What is RON?', question_normalized: 'what is ron?',
                            reason: 'model_no_answer', fix_status: 'ready', fix_analysis_count: 2)
  end

  it 'allows re-analysis without limit by default' do
    expect(record.analysis_allowed?).to be(true)
  end

  it 'blocks re-analysis once the per-question cap is reached' do
    Ai::GapSettings.update!(account.id, 'maxAnalysesPerQuestion' => 2)
    expect(record.analysis_allowed?).to be(false)

    Ai::GapSettings.update!(account.id, 'maxAnalysesPerQuestion' => 3)
    expect(record.analysis_allowed?).to be(true)
  end

  it 'never re-queues running or approved gaps' do
    record.update!(fix_status: 'approved')
    expect(record.analysis_allowed?).to be(false)
  end
end
