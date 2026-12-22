require 'rails_helper'

RSpec.describe AiTools::RagIndexer do
  let(:account) { create(:account) }
  let(:source) do
    AiToolsRagSource.create!(
      account: account, name: 'main_site',
      default_value: { 'type' => 'rag_site', 'url' => 'https://example.com', 'enabled' => true },
      is_active: true
    )
  end

  before do
    source
    AiToolsTenantRoute.create!(
      account_id: account.id, chatwoot_api_workflow_id: SecureRandom.uuid,
      bot_api_token: 'bot-token', agent_api_token: 'agent-token',
      chatwoot_base_url: 'http://chatwoot:3000', is_active: true
    )
    allow(Ai::RagIndexJob).to receive(:perform_later)
  end

  it 'resumes a paused run instead of creating a new one' do
    paused = AiToolsRagRun.create!(
      account: account, status: 'paused', started_at: 1.minute.ago,
      paused_at: Time.current, pause_reason: 'out_of_credits', pending_pages: 2
    )

    result = described_class.new(account, nil).start!

    expect(result.id).to eq(paused.id)
    expect(paused.reload).to have_attributes(status: 'running', paused_at: nil, pause_reason: nil)
    expect(Ai::RagIndexJob).to have_received(:perform_later).with(account.id, paused.id)
  end

  describe 'fresh re-index' do
    def ledger_urls
      ActiveRecord::Base.connection.select_values("SELECT url FROM ai_tools_rag_pages WHERE account_id = #{account.id} ORDER BY url")
    end

    before do
      ActiveRecord::Base.connection.execute(
        'INSERT INTO ai_tools_rag_pages (account_id, url, site, content_hash, chunk_count) ' \
        "VALUES (#{account.id}, 'https://example.com/a', 'https://example.com', 'h', 2), " \
        "(#{account.id}, 'file://keep', 'file://keep', 'h', 1), " \
        "(#{account.id}, 'file://keep#page=1', 'file://keep#page=1', 'h', 1)"
      )
      AiToolsRagSource.create!(account: account, name: 'doc', is_active: true,
                           default_value: { 'source_type' => 'file', 'source_key' => 'file://keep' })
    end

    it 'forgets saved website pages but keeps file pages' do
      described_class.new(account, nil).start!(fresh: true)

      expect(ledger_urls).to eq(['file://keep', 'file://keep#page=1'])
    end

    it 'marks the run as fresh so the history can show it' do
      expect(described_class.new(account, nil).start!(fresh: true).fresh).to be(true)
    end

    it 'treats a missing fresh value as a normal, non-fresh run' do
      expect(described_class.new(account, nil).start!(fresh: nil).fresh).to be(false)
    end

    it 'keeps saved pages on a normal re-index' do
      described_class.new(account, nil).start!

      expect(ledger_urls).to eq(['file://keep', 'file://keep#page=1', 'https://example.com/a'].sort)
    end

    it 'replaces a paused run' do
      paused = AiToolsRagRun.create!(account: account, status: 'paused', started_at: 1.hour.ago, paused_at: Time.current)

      run = described_class.new(account, nil).start!(fresh: true)

      expect(run.id).not_to eq(paused.id)
      expect(paused.reload.status).to eq('failed')
    end
  end

  describe 'daily run limit' do
    before do
      Ai::ReindexCooldown.update!(account.id, 0)
      2.times { |i| AiToolsRagRun.create!(account: account, status: 'success', started_at: (i + 1).hours.ago, finished_at: i.hours.ago) }
    end

    it 'is unlimited by default' do
      expect { described_class.new(account, nil).start! }.not_to raise_error
    end

    it 'blocks a run once the limit is reached' do
      Ai::ReindexCooldown.update_max_runs!(account.id, 2)

      expect { described_class.new(account, nil).start! }.to raise_error(AiTools::RagIndexer::Error, /Daily re-index limit reached/)
    end

    it 'ignores runs older than 24 hours' do
      Ai::ReindexCooldown.update_max_runs!(account.id, 3)
      AiToolsRagRun.create!(account: account, status: 'success', started_at: 2.days.ago, finished_at: 2.days.ago)

      expect { described_class.new(account, nil).start! }.not_to raise_error
    end
  end

  describe 'wait time between runs' do
    before { AiToolsRagRun.create!(account: account, status: 'success', started_at: 3.minutes.ago, finished_at: 2.minutes.ago) }

    it 'blocks a new run inside the default 5 minutes' do
      expect { described_class.new(account, nil).start! }.to raise_error(AiTools::RagIndexer::Error, /Please wait/)
    end

    it 'uses the superadmin wait time' do
      Ai::ReindexCooldown.update!(account.id, 2)

      expect(described_class.new(account, nil).start!).to be_a(AiToolsRagRun)
    end
  end
end
