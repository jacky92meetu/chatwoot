require 'rails_helper'

RSpec.describe Ai::RagEvaluation do
  let(:account) { create(:account) }

  it 'records retrieval metrics and deterministic expected-answer passes' do
    first = AiToolsRagEvalCase.create!(
      account: account, name: 'refunds', question: 'How do refunds work?', expected_source: '/refunds',
      expected_answer: 'within 30 days'
    )
    second = AiToolsRagEvalCase.create!(
      account: account, name: 'shipping', question: 'How long is shipping?', expected_source: '/shipping',
      expected_answer: 'ships in five days'
    )
    refund_result = {
      rows: [{ 'source' => '/refunds' }, { 'source' => '/other' }],
      answer: 'Refunds are available within 30 days.',
      trace: {}
    }
    shipping_result = { rows: [{ 'source' => '/other' }], answer: 'I do not know.', trace: {} }
    routers = [
      instance_double(Ai::HubRouter, evaluate_rag: refund_result),
      instance_double(Ai::HubRouter, evaluate_rag: shipping_result)
    ]
    allow(Ai::HubRouter).to receive(:new).and_return(*routers)

    run = described_class.new(account_id: account.id).run!

    expect(run).to have_attributes(status: 'completed', account_id: account.id)
    expect(run.metrics).to include(
      'case_count' => 2,
      'hit_at_k' => 0.5,
      'mrr' => 0.5,
      'answer_pass_rate' => 0.5,
      'answer_judge' => 'expected_answer_phrase_v1'
    )
    expect(run.results.map { |result| result['case_id'] }).to contain_exactly(first.id, second.id)
  end
end
