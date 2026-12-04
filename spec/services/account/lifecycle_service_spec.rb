require 'rails_helper'

RSpec.describe Account::LifecycleService do
  let(:account) { create(:account) }
  let(:provisioner) { instance_double(Whatsapp::EvolutionProvisioner, suspend_account: true, resume_account: true) }

  before do
    allow(Whatsapp::EvolutionClient).to receive(:configured?).and_return(true)
    allow(Whatsapp::EvolutionProvisioner).to receive(:new).with(account).and_return(provisioner)
    allow(Ai::ReplySession).to receive(:clear_for_account!)
  end

  it 'enqueues a lifecycle job when the account status changes' do
    allow(Account::LifecycleJob).to receive(:perform_later)

    account.update!(status: :suspended)

    expect(Account::LifecycleJob).to have_received(:perform_later).with(account.id, 'active', 'suspended')
  end

  it 'suspends WhatsApp and clears reply sessions' do
    account.update_columns(status: :suspended)

    expect(provisioner).to receive(:suspend_account)
    described_class.new(account, previous_status: 'active', current_status: 'suspended').perform

    expect(Ai::ReplySession).to have_received(:clear_for_account!).with(account.id)
  end

  it 'resumes WhatsApp without recreating sessions' do
    account.update_columns(status: :active)

    expect(provisioner).to receive(:resume_account)
    described_class.new(account, previous_status: 'suspended', current_status: 'active').perform

    expect(Ai::ReplySession).not_to have_received(:clear_for_account!)
  end
end
