require 'rails_helper'

RSpec.describe Ai::CustomerPhone do
  let(:contact) { instance_double(Contact, phone_number: '+60123456789', identifier: nil) }
  let(:contact_inbox) { instance_double(ContactInbox, source_id: nil) }
  let(:conversation) { instance_double(Conversation, contact: contact, contact_inbox: contact_inbox) }

  describe '.normalize' do
    it 'normalizes E.164 and local digit formats' do
      expect(described_class.normalize('+60123456789')).to eq('+60123456789')
      expect(described_class.normalize('60123456789')).to eq('+60123456789')
    end

    it 'normalizes a direct WhatsApp JID and whatsapp: source prefix' do
      expect(described_class.normalize('60123456789@s.whatsapp.net')).to eq('+60123456789')
      expect(described_class.normalize('whatsapp:+60123456789')).to eq('+60123456789')
    end

    it 'rejects group JIDs and opaque identifiers' do
      expect(described_class.normalize('120363000000000000@g.us')).to be_nil
      expect(described_class.normalize('customer-uuid')).to be_nil
      expect(described_class.normalize(nil)).to be_nil
    end
  end

  describe '.for' do
    it 'prefers the sender phone and falls back to the conversation contact' do
      message = instance_double(
        Message,
        sender: instance_double(Contact, phone_number: '+60199999999', custom_attributes: {})
      )

      expect(described_class.for(message: message, conversation: conversation)).to eq('+60199999999')
    end

    it 'falls back to contact inbox source_id when the contact has no phone' do
      contact = instance_double(Contact, phone_number: nil, identifier: nil)
      contact_inbox = instance_double(ContactInbox, source_id: '+60123456789')
      conversation = instance_double(Conversation, contact: contact, contact_inbox: contact_inbox)
      message = instance_double(Message, sender: nil)

      expect(described_class.for(message: message, conversation: conversation)).to eq('+60123456789')
    end

    it 'returns nil for a group conversation' do
      contact = instance_double(Contact, phone_number: nil, identifier: '120363000000000000@g.us')
      contact_inbox = instance_double(ContactInbox, source_id: '120363000000000000@g.us')
      conversation = instance_double(Conversation, contact: contact, contact_inbox: contact_inbox)

      expect(described_class.for(message: instance_double(Message, sender: nil), conversation: conversation)).to be_nil
    end
  end
end
