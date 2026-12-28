require 'rails_helper'

RSpec.describe Ai::GapAnalyzer do
  let(:account) { create(:account) }
  let(:query) do
    AiToolsAiUnansweredQuery.create!(
      account: account, question: 'How can I pay?', question_normalized: 'how can i pay?', reason: 'no_context'
    )
  end

  it 'stores only the original-question embedding for later gap clustering' do
    cfg = { model_providers: { 'embedding' => { 'provider' => 'openrouter' } } }
    rag = { 'embeddingModel' => 'provider/embed' }
    original_vector = [1.0, 0.0]
    client = instance_double(
      Ai::OpenRouter,
      embeddings: { 'data' => [{ 'embedding' => original_vector }] }
    )
    analyzer = described_class.new(query)
    analyzer.instance_variable_set(:@cfg, cfg)
    analyzer.instance_variable_set(:@rag, rag)
    allow(analyzer).to receive(:llm).with('embedding').and_return(client)
    allow(analyzer).to receive(:track)
    allow(Ai::RagEmbeddingIndex).to receive(:request_dimensions).with(rag).and_return(nil)
    allow(Ai::RagEmbeddingIndex).to receive(:query_vector) { |_id, vector, **_options| vector }
    analyzer.send(:embed_question)
    analyzer.send(:embed_question, 'alternate search wording')

    expect(query.reload.question_embedding).to eq(original_vector)
    expect(query.question_embedding_signature).to be_present
  end
end
