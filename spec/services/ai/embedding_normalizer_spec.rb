require 'rails_helper'

RSpec.describe Ai::EmbeddingNormalizer do
  it 'pads lower-dimensional embeddings to the storage dimension' do
    vector = Array.new(1536, 0.1)

    normalized = described_class.normalize(vector)

    expect(normalized.length).to eq(4096)
    expect(normalized.first(1536)).to eq(vector)
    expect(normalized.last(2560)).to all(eq(0))
  end

  it 'keeps embeddings already at the storage dimension' do
    vector = Array.new(4096, 0.1)

    expect(described_class.normalize(vector)).to eq(vector)
  end

  it 'rejects embeddings larger than the storage dimension' do
    expect do
      described_class.normalize(Array.new(4097, 0.1))
    end.to raise_error(ArgumentError, /supports up to 4096/)
  end
end
