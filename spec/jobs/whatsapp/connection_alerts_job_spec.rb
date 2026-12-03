require 'rails_helper'

RSpec.describe Whatsapp::ConnectionAlertsJob do
  it 'syncs the connection alerts for the inbox' do
    inbox = create(:channel_api).inbox
    allow(Whatsapp::ConnectionAlerts).to receive(:sync)

    described_class.perform_now(inbox.id)

    expect(Whatsapp::ConnectionAlerts).to have_received(:sync).with(inbox, nil)
  end

  it 'does not fail when the inbox no longer exists' do
    expect { described_class.perform_now(-1) }.not_to raise_error
  end
end
