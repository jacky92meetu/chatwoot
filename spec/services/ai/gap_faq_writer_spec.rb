require 'rails_helper'

RSpec.describe Ai::GapFaqWriter do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:record) do
    N8nAiUnansweredQuery.create!(
      account: account, question: 'What is RON?', question_normalized: 'what is ron?', reason: 'model_no_answer',
      fix_status: 'ready',
      ai_analysis: { 'faq_question' => 'What is RON?', 'faq_answer' => 'RON is our loyalty currency.' }
    )
  end

  def source
    N8nHubConfig.find_by(account_id: account.id, config_type: 'rag_site', name: described_class::SOURCE_NAME)
  end

  it 'saves the approved answer as a file source so website re-indexes keep it, and queues indexing' do
    expect { described_class.new(record, user: user).call }.to have_enqueued_job(Ai::GapFixIndexJob).with(record.id)

    expect(source.value['source_type']).to eq('file')
    expect(source.rag_file.content).to include("## What is RON?\nRON is our loyalty currency.")
    expect(record.reload).to have_attributes(fix_status: 'approved', fix_credits_charged: 0, fix_approved_by_id: user.id)
  end

  it 'appends to the existing FAQ source instead of creating another' do
    described_class.new(record, user: user).call
    second = N8nAiUnansweredQuery.create!(account: account, question: 'Q2', question_normalized: 'q2', reason: 'no_context',
                                          fix_status: 'ready')

    described_class.new(second, user: user, question: 'Q2?', answer: 'A2').call

    expect(N8nHubConfig.where(account_id: account.id, config_type: 'rag_site').count).to eq(1)
    expect(source.rag_file.content).to include('## What is RON?', '## Q2?')
  end

  it 'uses the edited answer and rejects an empty one' do
    record.update!(ai_analysis: {})

    expect { described_class.new(record, user: user, answer: '').call }.to raise_error(described_class::Error, /answer is empty/)
    expect { described_class.new(record, user: user, answer: 'Edited').call }.not_to raise_error
    expect(source.rag_file.content).to include('Edited')
  end

  it 'only approves ready fixes' do
    record.update!(fix_status: 'queued')

    expect { described_class.new(record, user: user).call }.to raise_error(described_class::Error, /ready/)
  end

  context 'with a configured charge in credit mode' do
    before do
      N8nTenantRoute.create!(account_id: account.id, chatwoot_api_workflow_id: SecureRandom.uuid, bot_api_token: 'b',
                             agent_api_token: 'a', chatwoot_base_url: 'http://chatwoot:3000', is_active: true)
      N8nHubConfig.create!(account_id: account.id, config_type: 'setting', name: 'package_limit',
                           default_value: { 'value' => { 'ai_quota_mode' => 'credit' } })
      allow(N8n::AiQuota).to receive(:broadcast)
      N8n::AiQuota.add_credits!(account.id, amount: 10)
      Ai::GapSettings.update!(account.id, 'approveChargeCredits' => 2)
    end

    it 'charges the configured credits only on approval' do
      described_class.new(record, user: user).call

      expect(N8n::AiQuota.status(account.id)[:remaining]).to eq(8)
      expect(record.reload.fix_credits_charged).to eq(2)
    end

    it 'blocks approval and writes nothing when credits are insufficient' do
      Ai::GapSettings.update!(account.id, 'approveChargeCredits' => 50)

      expect { described_class.new(record, user: user).call }.to raise_error(described_class::Error, /Not enough AI credits/)
      expect(source).to be_nil
      expect(record.reload.fix_status).to eq('ready')
    end
  end
end
