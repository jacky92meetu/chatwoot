require 'rails_helper'

RSpec.describe Ai::SpokeDescribeJob do
  let!(:account) { create(:account) }
  let(:import) { AiToolsSpokeImport.create!(account: account, name: 'imp', url: 'https://api.test/o.json') }
  let(:template) { AiTools::SpokeTemplate.build(method: 'GET', url: 'https://api.test/items', headers: {}, body: nil) }

  def spoke(name, active)
    AiToolsSpokeConfig.create!(account: account, name: name, api_template: template, is_active: active, import_id: import.id,
                           ai_intent_instruction: 'old')
  end

  before do
    allow(AiTools::SpokeUrlGuard).to receive_messages(allowed?: true, template_error: nil)
    allow(Ai::SpokeDescribeFeature).to receive(:check!)
    import
  end

  it 'regenerates only active spokes of the import and reports progress' do
    active = spoke('active_one', true)
    inactive = spoke('inactive_one', false)
    describer = instance_double(Ai::SpokeDescriber, call: { 'ai_intent_instruction' => 'Use when new' })
    allow(Ai::SpokeDescriber).to receive(:new).and_return(describer)

    described_class.perform_now(account.id, import.id)

    expect(active.reload.ai_intent_instruction).to eq('Use when new')
    expect(inactive.reload.ai_intent_instruction).to eq('old')
    expect(described_class.progress(account.id)).to include('state' => 'finished', 'total' => 1, 'done' => 1, 'failed' => 0)
    expect(described_class.running?(account.id)).to be(false)
  end

  it 'stops when the daily limit is reached' do
    spoke('active_one', true)
    allow(Ai::SpokeDescribeFeature).to receive(:check!).and_raise(Ai::SpokeDescribeFeature::InvalidError, 'limit')

    described_class.perform_now(account.id, import.id)

    expect(described_class.progress(account.id)).to include('state' => 'stopped', 'error' => 'limit')
  end
end
