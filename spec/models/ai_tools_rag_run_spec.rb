require 'rails_helper'

RSpec.describe AiToolsRagRun do
  let(:account) { create(:account) }

  def run!(status:, started_at:, progress_at: nil, paused_at: nil, account: nil)
    owner = account || self.account
    described_class.create!(account_id: owner.id, status: status, started_at: started_at,
                            progress_at: progress_at, paused_at: paused_at)
  end

  it 'keeps a long-running job alive while it keeps reporting progress' do
    active = run!(status: 'running', started_at: 3.hours.ago, progress_at: 1.minute.ago)

    described_class.expire_stale!(account.id)

    expect(active.reload.status).to eq('running')
  end

  it 'fails a running job that stopped reporting progress' do
    stale = run!(status: 'running', started_at: 3.hours.ago, progress_at: nil)

    described_class.expire_stale!(account.id)

    expect(stale.reload).to have_attributes(status: 'failed',
                                            error: 'The run stopped reporting progress and was marked as failed.')
  end

  it 'expires a paused run only after the long idle period' do
    old = run!(status: 'paused', started_at: 40.days.ago, paused_at: 31.days.ago)
    recent = run!(status: 'paused', started_at: 1.day.ago, paused_at: 1.day.ago, account: create(:account))

    described_class.expire_stale!(account.id)
    described_class.expire_stale!(recent.account_id)

    expect(old.reload.status).to eq('failed')
    expect(recent.reload.status).to eq('paused')
  end
end
