require 'rails_helper'

RSpec.describe Ai::GapFaqEntryManager do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:manager) { described_class.new(account: account, user: user) }

  describe '#create' do
    it 'creates a manual entry in the auto-managed gap source and queues indexing' do
      expect { manager.create(question: 'What is RON?', answer: 'RON is our loyalty currency.') }
        .to have_enqueued_job(Ai::GapFaqEntryIndexJob)

      entry = AiToolsAiGapFaqEntry.find_by(account_id: account.id, question: 'What is RON?')
      expect(entry).to have_attributes(answer: 'RON is our loyalty currency.', origin: 'manual', auto_approved: false,
                                       created_by_id: user.id)
      source = AiToolsRagSource.find_by(account_id: account.id, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME)
      expect(source.value).to include('source_type' => 'file', 'enabled' => true)
    end

    it 'rejects empty, too long and duplicate entries' do
      expect { manager.create(question: '', answer: 'A') }.to raise_error(described_class::Error, /question is empty/)
      expect { manager.create(question: 'Q', answer: ' ') }.to raise_error(described_class::Error, /answer is empty/)
      expect { manager.create(question: 'Q' * 501, answer: 'A') }.to raise_error(described_class::Error, /characters or fewer/)
      expect { manager.create(question: 'Q', answer: 'A' * 4001) }.to raise_error(described_class::Error, /characters or fewer/)

      manager.create(question: 'What is RON?', answer: 'RON is our loyalty currency.')
      expect { manager.create(question: 'what is ron?', answer: 'Other') }
        .to raise_error(described_class::Error, /already exists/)
    end
  end

  describe '#update' do
    it 'updates an entry, syncs the linked gap analysis and queues indexing' do
      query = AiToolsAiUnansweredQuery.create!(account: account, question: 'What is RON?', question_normalized: 'what is ron?',
                                           reason: 'no_context', fix_status: 'approved',
                                           ai_analysis: { 'approved_entry_id' => nil, 'approved_question' => 'What is RON?',
                                                          'approved_answer' => 'Old' })
      entry = manager.create(question: 'What is RON?', answer: 'Old')
      query.update!(ai_analysis: query.ai_analysis.merge('approved_entry_id' => entry.id))
      entry.update!(query_id: query.id)

      expect { manager.update(entry, question: 'What is RON?', answer: 'New') }
        .to have_enqueued_job(Ai::GapFaqEntryIndexJob).with(entry.id)

      expect(entry.reload.answer).to eq('New')
      expect(query.reload.ai_analysis).to include('approved_question' => 'What is RON?', 'approved_answer' => 'New')
    end

    it 'rejects a duplicate question on another entry' do
      first = manager.create(question: 'Q1', answer: 'A1')
      manager.create(question: 'Q2', answer: 'A2')

      expect { manager.update(first, question: 'q2', answer: 'A1') }
        .to raise_error(described_class::Error, /already exists/)
    end
  end

  describe '#destroy' do
    it 'removes the entry and its indexed key' do
      entry = manager.create(question: 'Q', answer: 'A')
      source = AiToolsRagSource.find_by(account_id: account.id, name: Ai::GapFaqWriter::ENTRY_SOURCE_NAME)
      key = Ai::GapFaqWriter.entry_key(source, entry)
      allow(Ai::RagIndexer).to receive(:cleanup_file)

      manager.destroy(entry)

      expect(AiToolsAiGapFaqEntry.exists?(entry.id)).to be(false)
      expect(Ai::RagIndexer).to have_received(:cleanup_file).with(account.id, key)
    end

    it 'reverts the gap fix when the entry is linked to an approved gap' do
      query = AiToolsAiUnansweredQuery.create!(account: account, question: 'Q', question_normalized: 'q', reason: 'no_context',
                                           fix_status: 'approved', ai_analysis: {})
      entry = manager.create(question: 'Q', answer: 'A')
      query.update!(ai_analysis: { 'approved_entry_id' => entry.id })
      entry.update!(query_id: query.id)
      allow(Ai::GapFixReverter).to receive(:new).and_return(instance_double(Ai::GapFixReverter, call: query))

      manager.destroy(entry)

      expect(Ai::GapFixReverter).to have_received(:new).with(query)
    end
  end
end
