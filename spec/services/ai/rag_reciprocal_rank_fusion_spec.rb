require 'rails_helper'

RSpec.describe Ai::RagReciprocalRankFusion do
  it 'combines independent ranks and retains exact keyword-only candidates' do
    vector = [{ 'content' => 'shared', 'source' => '/a' }, { 'content' => 'vector-only', 'source' => '/b' }]
    full_text = [{ 'content' => 'shared', 'source' => '/a' }, { 'content' => 'text-only', 'source' => '/c' }]
    keywords = [{ 'content' => 'keyword-only', 'source' => '/d' }]

    rows = described_class.combine(vector_rows: vector, full_text_rows: full_text, keyword_rows: keywords, rank_constant: 60)

    expect(rows.first['content']).to eq('shared')
    expect(rows.map { |row| row['content'] }).to contain_exactly('shared', 'vector-only', 'text-only', 'keyword-only')
    expect(rows.first['rrf_score']).to be > rows.second['rrf_score']
  end

  it 'keeps identical passages from different sources distinct for citations' do
    rows = described_class.combine(
      vector_rows: [{ 'content' => 'same passage', 'source' => '/first' },
                    { 'content' => 'same passage', 'source' => '/second' }],
      full_text_rows: [],
      keyword_rows: [],
      rank_constant: 60
    )

    expect(rows.map { |row| row['source'] }).to contain_exactly('/first', '/second')
  end
end
