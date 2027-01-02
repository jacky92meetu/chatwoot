require 'rails_helper'

RSpec.describe Ai::ReindexCooldown do
  let(:account) { create(:account) }

  def add_run(started_at)
    AiToolsRagRun.create!(account: account, status: 'success', started_at: started_at, finished_at: started_at)
  end

  describe '.daily_status' do
    before { described_class.update_max_runs!(account.id, 2) }

    it 'has no wait while under the limit' do
      add_run(1.hour.ago)

      expect(described_class.daily_status(account.id)).to include(reached: false, seconds_until_available: 0)
    end

    it 'counts down to when the oldest run leaves the 24 hour window' do
      add_run(22.hours.ago)
      add_run(1.hour.ago)

      status = described_class.daily_status(account.id)

      expect(status[:reached]).to be(true)
      expect(status[:seconds_until_available]).to be_within(5).of(2.hours.to_i)
    end

    it 'counts file uploads from the last 24 hours together with runs' do
      source = AiToolsRagSource.create!(account: account, name: 'doc', default_value: { 'source_type' => 'file' })
      [23.hours.ago, 2.days.ago].each do |created_at|
        AiToolsRagUpload.create!(account: account, source: source, filename: 'a.txt', created_at: created_at)
      end
      add_run(1.hour.ago)

      status = described_class.daily_status(account.id)

      expect(status).to include(used: 2, reached: true)
      expect(status[:seconds_until_available]).to be_within(5).of(1.hour.to_i)
    end
  end

  describe '.wait_seconds' do
    it 'is zero without runs' do
      expect(described_class.wait_seconds(account.id)).to eq(0)
    end

    it 'counts down the short wait between runs' do
      described_class.update!(account.id, 5)
      add_run(1.minute.ago)

      expect(described_class.wait_seconds(account.id)).to be_within(5).of(4.minutes.to_i)
    end
  end
end
