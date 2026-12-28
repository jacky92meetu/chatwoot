require 'rails_helper'

RSpec.describe Ai::GapFaqWriter do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:record) do
    AiToolsAiUnansweredQuery.create!(
      account: account, question: 'What is RON?', question_normalized: 'what is ron?', reason: 'model_no_answer',
      fix_status: 'ready',
      ai_analysis: { 'faq_question' => 'What is RON?', 'faq_answer' => 'RON is our loyalty currency.' }
    )
  end

  def source
    AiToolsRagSource.find_by(account_id: account.id, name: described_class::ENTRY_SOURCE_NAME)
  end

  it 'saves the approved answer as a file source so website re-indexes keep it, and queues indexing' do
    expect { described_class.new(record, user: user).call }.to have_enqueued_job(Ai::GapFixIndexJob).with(record.id)

    expect(source.value['source_type']).to eq('file')
    expect(AiToolsAiGapFaqEntry.find_by(query_id: record.id)).to have_attributes(question: 'What is RON?', answer: 'RON is our loyalty currency.',
                                                                              origin: 'ai', auto_approved: false)
    expect(record.reload).to have_attributes(fix_status: 'approved', fix_credits_charged: 0, fix_approved_by_id: user.id)
  end

  it 'stores each approval as its own entry in the one FAQ source' do
    described_class.new(record, user: user).call
    second = AiToolsAiUnansweredQuery.create!(account: account, question: 'Q2', question_normalized: 'q2', reason: 'no_context',
                                          fix_status: 'ready')

    described_class.new(second, user: user, question: 'Q2?', answer: 'A2').call

    expect(AiToolsRagSource.where(account_id: account.id).count).to eq(1)
    expect(AiToolsAiGapFaqEntry.where(account_id: account.id).pluck(:question)).to contain_exactly('What is RON?', 'Q2?')
  end

  it 'uses the edited answer and rejects an empty one' do
    record.update!(ai_analysis: {})

    expect { described_class.new(record, user: user, answer: '').call }.to raise_error(described_class::Error, /answer is empty/)
    expect { described_class.new(record, user: user, answer: 'Edited').call }.not_to raise_error
    expect(AiToolsAiGapFaqEntry.find_by(query_id: record.id).answer).to eq('Edited')
  end

  it 'rejects a second answer for the same question' do
    described_class.new(record, user: user).call
    again = AiToolsAiUnansweredQuery.create!(account: account, question: 'what is ron?', question_normalized: 'what is ron?',
                                         reason: 'no_context', fix_status: 'ready')

    expect { described_class.new(again, user: user, answer: 'Other').call }.to raise_error(described_class::Error, /already exists/)
  end

  it 'flags auto approvals and agent-learned entries' do
    record.update!(ai_analysis: record.ai_analysis.merge('agent_evidence' => true))

    described_class.new(record, user: nil, auto: true).call

    expect(AiToolsAiGapFaqEntry.find_by(query_id: record.id)).to have_attributes(origin: 'agent', auto_approved: true)
    expect(record.reload.fix_auto_approved).to be(true)
  end

  it 'only approves ready fixes' do
    record.update!(fix_status: 'queued')

    expect { described_class.new(record, user: user).call }.to raise_error(described_class::Error, /ready/)
  end

  it 'charges the configured approve credits when approving an AI suggestion' do
    Ai::GapSettings.update!(account.id, 'approveChargeCredits' => 5)
    allow(AiTools::AiQuota).to receive(:active?).and_return(true)
    allow(AiTools::AiQuota).to receive(:status).and_return({ enabled: true, unlimited: true })
    allow(AiTools::AiQuota).to receive(:consume!).and_return({ ok: true })

    described_class.new(record, user: user).call

    expect(record.reload.fix_credits_charged).to eq(5)
    expect(AiTools::AiQuota).to have_received(:consume!).with(account.id, hash_including(amount: 5, reason: 'knowledge_gap_fix'))
  end

  describe 'manual fix' do
    it 'saves an admin answer for an open gap that has no analysis, for free' do
      gap = AiToolsAiUnansweredQuery.create!(account: account, question: 'Q3', question_normalized: 'q3', reason: 'no_context')

      described_class.new(gap, user: user, question: 'Q3?', answer: 'A3', manual: true).call

      expect(gap.reload).to have_attributes(fix_status: 'approved', fix_credits_charged: 0)
      expect(AiToolsAiGapFaqEntry.find_by(query_id: gap.id)).to have_attributes(answer: 'A3', origin: 'manual')
    end

    it 'refuses gaps that are queued or already approved' do
      record.update!(fix_status: 'analyzing')

      expect { described_class.new(record, user: user, answer: 'A', manual: true).call }
        .to raise_error(described_class::Error, /manually/)
    end
  end

  describe 'URL fix' do
    let(:url) { 'https://example.com/loyalty' }

    it 'saves the URL as a URL source and queues the re-index instead of the FAQ text' do
      expect { described_class.new(record, user: user, answer: '', url: url).call }
        .to have_enqueued_job(Ai::GapUrlIndexJob).with(record.id)

      row = AiToolsRagSource.find_by(account_id: account.id)
      expect(row.value).to include('source_type' => 'url', 'url' => url, 'enabled' => true)
      expect(source).to be_nil
      expect(record.reload.ai_analysis['approved_url']).to eq(url)
    end

    it 'refuses a URL that a spoke already calls' do
      AiToolsSpokeConfig.create!(account_id: account.id, name: 'loyalty_api', is_active: true, parameters: {},
                             api_template: %({"url":"#{url}.json"}))

      expect { described_class.new(record, user: user, answer: '', url: "#{url}.json").call }
        .to raise_error(described_class::Error, /JSON API/)
    end

    it 'reuses an existing source for the same URL' do
      2.times do
        gap = AiToolsAiUnansweredQuery.create!(account: account, question: 'Q', question_normalized: 'q', reason: 'no_context')
        described_class.new(gap, user: user, url: url, manual: true).call
      end

      expect(AiToolsRagSource.where(account_id: account.id).count).to eq(1)
    end

    it 'rejects a non-public URL' do
      expect { described_class.new(record, user: user, url: 'http://localhost/x').call }
        .to raise_error(described_class::Error, /public/)
    end
  end
end
