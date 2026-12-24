require 'rails_helper'

RSpec.describe Ai::RagFullTextSearch do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }

  it 'returns account-scoped rows matching the full-text query' do
    connection = ActiveRecord::Base.connection
    connection.execute(
      ActiveRecord::Base.sanitize_sql_array(
        ['INSERT INTO ai_tools_docs (account_id, "pageContent", metadata) VALUES (?, ?, ?::jsonb)',
         account.id, 'Refunds are available within thirty days.', { source: '/refunds', site: 'https://example.com' }.to_json]
      )
    )
    connection.execute(
      ActiveRecord::Base.sanitize_sql_array(
        ['INSERT INTO ai_tools_docs (account_id, "pageContent", metadata) VALUES (?, ?, ?::jsonb)',
         other_account.id, 'Refunds are available within thirty days.', { source: '/other', site: 'https://example.com' }.to_json]
      )
    )

    rows = described_class.search(
      account_id: account.id, question: 'refunds available', table: 'ai_tools_docs', limit: 5
    )

    expect(rows.map { |row| row['source'] }).to eq(['/refunds'])
    expect(rows.first['content']).to include('thirty days')
  end
end
