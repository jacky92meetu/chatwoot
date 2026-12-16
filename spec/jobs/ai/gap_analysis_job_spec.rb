require 'rails_helper'

RSpec.describe Ai::GapAnalysisJob do
  let(:account) { create(:account) }
  let(:record) do
    N8nAiUnansweredQuery.create!(account: account, question: 'What is RON?', question_normalized: 'what is ron?',
                                 reason: 'model_no_answer', fix_status: 'queued')
  end
  let(:analyzer) { instance_double(Ai::GapAnalyzer) }

  before { allow(Ai::GapAnalyzer).to receive(:new).and_return(analyzer) }

  it 'stores the suggested fix for review' do
    allow(analyzer).to receive(:call).and_return('verdict' => 'content_missing', 'faq_answer' => '', 'cost_usd' => 0.0004)

    described_class.perform_now(record.id)

    expect(record.reload).to have_attributes(fix_status: 'ready', analysis_cost_usd: BigDecimal('0.0004'))
    expect(record.ai_analysis['verdict']).to eq('content_missing')
  end

  it 'reuses a ready suggestion for the same question without an LLM call' do
    N8nAiUnansweredQuery.create!(account: account, question: 'What is RON?', question_normalized: 'what is ron?', reason: 'no_context',
                                 fix_status: 'ready', ai_analysis: { 'faq_answer' => 'RON is points.', 'cost_usd' => 0.01 })

    described_class.perform_now(record.id)

    expect(Ai::GapAnalyzer).not_to have_received(:new)
    expect(record.reload.ai_analysis).to include('faq_answer' => 'RON is points.', 'cost_usd' => 0.0, 'reused_from' => be_present)
  end

  it 'reuses a ready keyword-rule suggestion for the same question without an LLM call' do
    N8nAiUnansweredQuery.create!(account: account, question: 'What is RON?', question_normalized: 'what is ron?', reason: 'no_context',
                                 fix_status: 'ready', ai_analysis: { 'keyword_rule_draft' => { 'keywords' => ['ron'] }, 'cost_usd' => 0.01 })

    described_class.perform_now(record.id)

    expect(Ai::GapAnalyzer).not_to have_received(:new)
    expect(record.reload.ai_analysis).to include('keyword_rule_draft' => { 'keywords' => ['ron'] }, 'reused_from' => be_present)
  end

  it 'marks the gap failed instead of raising' do
    allow(analyzer).to receive(:call).and_raise('boom')

    expect { described_class.perform_now(record.id) }.not_to raise_error

    expect(record.reload.fix_status).to eq('failed')
    expect(record.ai_analysis['error']).to eq('boom')
  end

  it 'exits without analysing when auto-fix was switched off after queueing' do
    described_class.perform_now(record.id, true)

    expect(Ai::GapAnalyzer).not_to have_received(:new)
    expect(record.reload.fix_status).to be_nil
  end

  context 'with a charge in credit mode' do
    let(:answer) { { 'verdict' => 'content_missing', 'faq_answer' => 'RON is points.', 'cost_usd' => 0.0004 } }

    before do
      N8nTenantRoute.create!(account_id: account.id, chatwoot_api_workflow_id: SecureRandom.uuid, bot_api_token: 'b',
                             agent_api_token: 'a', chatwoot_base_url: 'http://chatwoot:3000', is_active: true)
      N8nHubConfig.create!(account_id: account.id, config_type: 'setting', name: 'package_limit',
                           default_value: { 'value' => { 'ai_quota_mode' => 'credit' } })
      allow(N8n::AiQuota).to receive(:broadcast)
      N8n::AiQuota.add_credits!(account.id, amount: 10)
      Ai::GapSettings.update!(account.id, 'approveChargeCredits' => 2)
    end

    it 'charges when the analysis suggests an answer' do
      allow(analyzer).to receive(:call).and_return(answer)

      described_class.perform_now(record.id)

      expect(N8n::AiQuota.status(account.id)[:remaining]).to eq(8)
      expect(record.reload.fix_credits_charged).to eq(2)
    end

    it 'does not charge when the answer is empty' do
      allow(analyzer).to receive(:call).and_return(answer.merge('faq_answer' => ''))

      described_class.perform_now(record.id)

      expect(N8n::AiQuota.status(account.id)[:remaining]).to eq(10)
      expect(record.reload.fix_credits_charged).to eq(0)
    end

    it 'charges when the analysis suggests a keyword rule' do
      allow(analyzer).to receive(:call).and_return(
        answer.merge('faq_answer' => '', 'keyword_rule_draft' => { 'keywords' => ['joey'] })
      )

      described_class.perform_now(record.id)

      expect(N8n::AiQuota.status(account.id)[:remaining]).to eq(8)
      expect(record.reload.fix_credits_charged).to eq(2)
    end

    it 'does not charge when the analysis fails' do
      allow(analyzer).to receive(:call).and_raise('boom')

      described_class.perform_now(record.id)

      expect(N8n::AiQuota.status(account.id)[:remaining]).to eq(10)
      expect(record.reload.fix_status).to eq('failed')
    end

    it 'skips the AI call when credits are insufficient' do
      Ai::GapSettings.update!(account.id, 'approveChargeCredits' => 50)

      described_class.perform_now(record.id)

      expect(Ai::GapAnalyzer).not_to have_received(:new)
      expect(record.reload.fix_status).to eq('failed')
      expect(record.ai_analysis['error']).to match(/Not enough AI credits/)
    end
  end
end
