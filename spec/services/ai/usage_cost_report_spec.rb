require 'rails_helper'

RSpec.describe Ai::UsageCostReport do
  subject(:report) { described_class.new(month: '2026-05') }

  let(:account) { create(:account) }
  let(:other) { create(:account) }
  let(:month) { Time.zone.local(2026, 5, 10) }

  def usage(acct, role, cost, at: month, **extra)
    AiToolsAiLlmUsage.create!({ account_id: acct.id, role: role, cost_usd: cost, input_tokens: 100, output_tokens: 20, created_at: at }.merge(extra))
  end

  before do
    usage(account, 'chat', 0.002)
    usage(account, 'intent', 0.001)
    usage(account, 'embedding', 0.5)
    usage(account, 'chat', 9, at: Time.zone.local(2026, 4, 30))
    usage(other, 'chat', 0.004)
  end

  it 'splits reply cost by role per account, ignoring other months and non-reply roles' do
    row = report.rows.find { |r| r.account_id == account.id }

    expect(row.roles).to eq('chat' => 0.002, 'intent' => 0.001)
    expect(row.reply_cost).to be_within(1e-9).of(0.003)
    expect(row.llm_calls).to eq(2)
  end

  it 'includes RAG and gap analysis cost from their own tables and totals every account' do
    AiToolsAiUnansweredQuery.create!(account: account, question: 'q', question_normalized: 'q', reason: 'no_docs',
                                 analysis_cost_usd: 0.25, analysed_at: month)
    row = report.rows.find { |r| r.account_id == account.id }

    expect(row.gap_cost).to eq(0.25)
    expect(report.totals.total_cost).to be_within(1e-9).of(0.25 + 0.003 + 0.004)
    expect(report.rows.first.account_id).to eq(account.id)
  end

  it 'separates gap test cost from reply cost and reports action credits' do
    usage(account, 'chat', 0.005, source: 'gap_faq_test')
    usage(account, 'chat', 0.007, source: 'spoke_describe')
    AiToolsAiActionCharge.create!(account_id: account.id, action: 'playground', credits: 3, mode: 'cycle', created_at: month)
    AiToolsAiActionCharge.create!(account_id: account.id, action: 'spoke_describe', credits: 2, mode: 'cycle', created_at: month)
    AiToolsAiActionCharge.create!(account_id: account.id, action: 'gap_faq_test', credits: 1, mode: 'cycle', created_at: month)

    row = report.rows.find { |r| r.account_id == account.id }

    expect(row.reply_cost).to be_within(1e-9).of(0.003)
    expect(row.gap_test_cost).to be_within(1e-9).of(0.005)
    expect(row.playground_credits).to eq(3)
    expect(row.spoke_credits).to eq(2)
    expect(row.gap_test_credits).to eq(1)
    expect(row.action_credits_total).to eq(6)
  end

  it 'falls back to the current month for an invalid month' do
    expect(described_class.new(month: 'nope').month_start).to eq(Time.current.beginning_of_month)
  end

  it 'includes reply suggestion cost in total cost' do
    usage(account, 'suggest', 0.006, source: 'reply_suggestion')
    row = report.rows.find { |r| r.account_id == account.id }

    expect(row.reply_suggestion_cost).to be_within(1e-9).of(0.006)
    expect(row.total_cost).to be_within(1e-9).of(0.009)
  end
end
