require 'rails_helper'

RSpec.describe Inbox do
  let(:inbox) { create(:inbox) }

  it 'defaults to direct replies and disallows groups' do
    expect(inbox.ai_reply_in_direct?).to be(true)
    expect(inbox.ai_reply_in_groups?).to be(false)
    expect(inbox.ai_reply_quote?).to be(false)
  end

  it 'matches an allowlisted group only' do
    inbox.update!(ai_reply_settings: { reply_in_groups: true, group_ids: ['120363000000000000@g.us'] })

    expect(inbox.ai_reply_group_allowed?('120363000000000000@g.us')).to be(true)
    expect(inbox.ai_reply_group_allowed?('120363999999999999@g.us')).to be(false)
  end

  it 'matches the keyword case-insensitively and ignores empty keywords' do
    expect(inbox.ai_reply_keyword_match?('anything')).to be(true)

    inbox.update!(ai_reply_settings: { keyword: 'Bot' })

    expect(inbox.ai_reply_keyword_match?('Hello @Bot')).to be(true)
    expect(inbox.ai_reply_keyword_match?('hello bot')).to be(true)
    expect(inbox.ai_reply_keyword_match?('robot')).to be(false)

    inbox.update!(ai_reply_settings: { keyword: '@bot' })

    expect(inbox.ai_reply_keyword_match?('Hello @bot')).to be(true)
    expect(inbox.ai_reply_keyword_match?('hello bot')).to be(true)
  end

  it 'exposes the follow-up session setting' do
    expect(inbox.ai_reply_followup_after_keyword?).to be(false)

    inbox.update!(ai_reply_settings: { followup_after_keyword: true })

    expect(inbox.ai_reply_followup_after_keyword?).to be(true)
  end
end
