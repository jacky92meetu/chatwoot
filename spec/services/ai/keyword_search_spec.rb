require 'rails_helper'

RSpec.describe Ai::KeywordSearch do
  describe '.terms' do
    it 'drops stopwords, short words and PII placeholders' do
      expect(described_class.terms('What is the <PERSON_1> refund policy for the premium plan?'))
        .to eq(%w[premium refund policy plan])
    end

    it 'builds bigrams for CJK text so non-spaced languages still match' do
      expect(described_class.terms('退款政策')).to eq(%w[退款 款政 政策])
    end
  end

  describe '.search' do
    let(:account) { create(:account) }
    let(:site) { 'file://guide#page=1' }

    def insert_doc(account_id, content, first: 0.1)
      values = Array.new(4096, 0.1)
      values[0] = first
      vector = "[#{values.join(',')}]"
      metadata = { 'source' => site, 'site' => site }.to_json
      AiToolsRagRun.connection.execute(
        ActiveRecord::Base.sanitize_sql_array(
          [
            'INSERT INTO ai_tools_docs (account_id, "pageContent", metadata, embedding) VALUES (?, ?, ?::jsonb, ?::vector)',
            account_id, content, metadata, vector
          ]
        )
      )
    end

    it 'ranks definition-style matches ahead of generic mentions' do
      insert_doc(account.id, 'MWD is used alongside nectar.')
      insert_doc(account.id, '30% Protein Staple: MWD (Modified Wombaroo Diet) or HPS.')
      insert_doc(account.id, 'Serve MWD every day.', first: 0.2)

      rows = described_class.search(account_id: account.id, question: 'What is MWD', table: 'ai_tools_docs',
                                    sites: [site], limit: 2)

      expect(rows.first['content']).to include('Modified Wombaroo Diet')
      expect(rows.first['score']).to eq(1)
    end
  end
end
