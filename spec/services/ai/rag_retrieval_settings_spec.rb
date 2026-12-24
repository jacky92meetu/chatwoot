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

  it 'keeps accuracy features disabled unless explicitly configured' do
    expect(described_class.resolve({})).to include(
      'contextualRetrievalEnabled' => false,
      'fusionMode' => 'legacy',
      'rrfK' => 60,
      'chunkStrategy' => 'fixed',
      'answerStrictness' => 'default'
    )
  end

  it 'validates accuracy feature options and resolves safe values' do
    expect(described_class.apply({}, 'contextualRetrievalEnabled' => true, 'fusionMode' => 'rrf',
                                  'rrfK' => 30, 'chunkStrategy' => 'structured', 'answerStrictness' => 'cited'))
      .to include('contextualRetrievalEnabled' => true, 'fusionMode' => 'rrf',
                  'rrfK' => 30, 'chunkStrategy' => 'structured', 'answerStrictness' => 'cited')

    expect { described_class.apply({}, 'fusionMode' => 'invalid') }
      .to raise_error(described_class::InvalidError, /fusionMode/)
    expect { described_class.apply({}, 'chunkStrategy' => 'invalid') }
      .to raise_error(described_class::InvalidError, /chunkStrategy/)
    expect { described_class.apply({}, 'answerStrictness' => 'invalid') }
      .to raise_error(described_class::InvalidError, /answerStrictness/)
    expect { described_class.apply({}, 'rrfK' => 0) }
      .to raise_error(described_class::InvalidError, /rrfK/)
  end
end
