require 'rails_helper'

RSpec.describe Ai::ReplySession do
  let(:conversation) { create(:conversation) }

  it 'clears only the target account sessions' do
    other_conversation = create(:conversation, account: create(:account))

    described_class.new(conversation).activate!
    described_class.new(other_conversation).activate!

    described_class.clear_for_account!(conversation.account_id)

    expect(described_class.new(conversation)).not_to be_active
    expect(described_class.new(other_conversation)).to be_active
  end
end
