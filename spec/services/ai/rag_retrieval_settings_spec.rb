require 'rails_helper'

RSpec.describe Ai::RagRetrievalSettings do
  it 'uses safe defaults and validates ranges' do
    values = described_class.resolve({})
    expect(values).to include('rerankEnabled' => false, 'rerankCandidates' => 10, 'chunkSize' => 1200,
                              'chunkOverlap' => 200, 'minScore' => 0.6, 'minMargin' => 0.02)

    expect { described_class.apply({}, 'rerankCandidates' => 99) }
      .to raise_error(described_class::InvalidError, /2 to 30/)
    expect { described_class.apply({}, 'chunkOverlap' => 900, 'chunkSize' => 1200) }
      .to raise_error(described_class::InvalidError, /half of chunkSize/)
    expect(described_class.apply({}, 'rerankEnabled' => true, 'chunkSize' => 800))
      .to include('rerankEnabled' => true, 'chunkSize' => 800)
  end
end
