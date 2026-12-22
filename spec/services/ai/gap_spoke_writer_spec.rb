require 'rails_helper'

RSpec.describe Ai::GapSpokeWriter do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :administrator) }
  let(:draft) do
    { 'name' => 'gap_test_jobs', 'description' => 'List jobs', 'url' => 'https://example.com/jobs.json?limit={limit}',
      'ai_output_instruction' => 'List max 10 jobs, one per line.' }
  end
  let(:record) do
    AiToolsAiUnansweredQuery.create!(account: account, question: 'top 3 jobs', question_normalized: 'top 3 jobs',
                                 reason: 'no_context', fix_status: 'ready', ai_analysis: { 'spoke_draft' => draft })
  end

  before { allow(AiTools::SpokeUrlGuard).to receive(:template_error).and_return(nil) }

  it 'creates the spoke from the draft and approves the gap' do
    described_class.new(record, user: user, draft: {}).call

    spoke = AiToolsSpokeConfig.find_by(account_id: account.id, name: 'gap_test_jobs')
    expect(AiTools::SpokeTemplate.parse(spoke.api_template)[:url]).to eq('https://example.com/jobs.json?limit={limit}')
    expect(spoke.ai_intent_instruction).to eq('List jobs')
    expect(spoke.ai_output_instruction).to eq('List max 10 jobs, one per line.')
    expect(record.reload).to have_attributes(fix_status: 'approved', fix_approved_by_id: user.id)
  end

  it 'uses admin edits and keeps names unique per account' do
    AiToolsSpokeConfig.create!(account: account, name: 'gap_test_jobs', api_template: 'curl -X GET https://example.com/x')

    described_class.new(record, user: user, draft: { 'description' => 'Edited' }).call

    copies = AiToolsSpokeConfig.where(account_id: account.id).where('name LIKE ?', 'gap_test_jobs_%')
    expect(copies.count).to eq(1)
    expect(copies.first.description).to eq('Edited')
  end

  it 'respects the package spoke limit' do
    allow(AiTools::Limits).to receive(:check!).and_raise(AiTools::Limits::LimitError, 'API spokes limit reached (1).')

    expect { described_class.new(record, user: user, draft: {}).call }.to raise_error(described_class::Error, /limit reached/)
    expect(AiToolsSpokeConfig.where(account_id: account.id, name: 'gap_test_jobs')).to be_empty
  end

  it 'only approves ready gaps that have a draft' do
    record.update!(ai_analysis: {})

    expect { described_class.new(record, user: user, draft: {}).call }.to raise_error(described_class::Error, /no spoke draft/)
  end
end
