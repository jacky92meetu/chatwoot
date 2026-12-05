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
end
