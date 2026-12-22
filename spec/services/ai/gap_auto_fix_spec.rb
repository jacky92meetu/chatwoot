require 'rails_helper'

RSpec.describe Ai::GapAutoFix do
  let(:account) { create(:account) }
  let(:record) do
    AiToolsAiUnansweredQuery.create!(account: account, question: 'What is RON?', question_normalized: 'what is ron?',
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
    AiToolsAiUnansweredQuery.create!(account: account, question: 'what is ron?', question_normalized: 'what is ron?',
                                 reason: 'no_context', fix_status: 'ready')
    expect(described_class.enqueue(record)).to be(false)
  end

  it 'respects the daily cap across manual and auto analyses' do
    Ai::GapSettings.update!(account.id, 'autoFix' => true, 'maxAnalysesPerDay' => 1)
    AiToolsAiUnansweredQuery.create!(account: account, question: 'Other', question_normalized: 'other', reason: 'no_context',
                                 fix_status: 'ready', fix_queued_at: 1.hour.ago)

    expect(described_class.enqueue(record)).to be(false)
  end

  describe 'conversation gaps' do
    let(:conversation) { create(:conversation, account: account, status: :open) }
    let(:gap) do
      AiToolsAiUnansweredQuery.create!(account: account, conversation_id: conversation.display_id, question: 'What is RON?',
                                   question_normalized: 'what is ron?', reason: 'model_no_answer')
    end

    before do
      Ai::GapSettings.update!(account.id, 'autoFix' => true)
      allow(Ai::GapFeature).to receive(:auto_fix_enabled?).and_return(true)
      allow(Ai::GapFeature).to receive(:fix_enabled?).and_return(true)
    end

    it 'waits until the conversation is resolved' do
      expect(described_class.enqueue(gap)).to be(false)

      conversation.update!(status: :resolved)
      expect { described_class.conversation_resolved(conversation) }.to have_enqueued_job(Ai::GapAnalysisJob).with(gap.id, true)
    end

    it 'refreshes a ready auto suggestion once the agent replied since' do
      conversation.update!(status: :resolved)
      gap.update!(fix_status: 'ready', fix_auto: true, agent_reply_signature: nil)
      create(:message, account: account, conversation: conversation, inbox: conversation.inbox, message_type: :outgoing,
                       sender: create(:user, account: account), content: 'RON is fuel.')
      gap.update!(source_message_id: 0)

      expect { described_class.conversation_resolved(conversation) }.to have_enqueued_job(Ai::GapAnalysisJob).with(gap.id, true)
    end
  end
end
