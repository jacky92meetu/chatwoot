require 'rails_helper'

RSpec.describe AiToolsAiUnansweredQuery, '#analysis_allowed?' do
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

RSpec.describe AiToolsAiUnansweredQuery, '.daily_analysis_limit' do
  let(:account) { create(:account) }

  def add_run(created_at)
    AiToolsAiGapAnalysisRun.create!(account_id: account.id, query_id: 1, auto: false, created_at: created_at)
  end

  it 'reports no wait while under the cap' do
    Ai::GapSettings.update!(account.id, 'maxAnalysesPerDay' => 2)
    add_run(1.hour.ago)

    expect(described_class.daily_analysis_limit(account.id)).to include(reached: false, seconds_until_available: 0)
  end

  it 'counts down to when the oldest run leaves the 24 hour window' do
    Ai::GapSettings.update!(account.id, 'maxAnalysesPerDay' => 2)
    add_run(20.hours.ago)
    add_run(1.hour.ago)

    status = described_class.daily_analysis_limit(account.id)

    expect(status[:reached]).to be(true)
    expect(status[:seconds_until_available]).to be_within(5).of(4.hours.to_i)
  end
end
