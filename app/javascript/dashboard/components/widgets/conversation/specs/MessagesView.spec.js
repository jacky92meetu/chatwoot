import MessagesView from '../MessagesView.vue';

const showBanner = context =>
  MessagesView.computed.showReauthorizationBanner.call(context);

const canReauthorize = context =>
  MessagesView.computed.canReauthorizeChannel.call(context);

describe('MessagesView channel warnings', () => {
  it('warns when the channel connection requires reauthorization', () => {
    const context = {
      inbox: { reauthorization_required: true },
      showWhatsappHealthBanner: false,
    };

    expect(showBanner(context)).toBe(true);
  });

  it('does not duplicate the personal WhatsApp health warning', () => {
    const context = {
      inbox: { personal_whatsapp: true, reauthorization_required: true },
      showWhatsappHealthBanner: true,
    };

    expect(showBanner(context)).toBe(false);
  });

  it('stays hidden for healthy channels and missing inboxes', () => {
    expect(
      showBanner({
        inbox: { reauthorization_required: false },
        showWhatsappHealthBanner: false,
      })
    ).toBe(false);
    expect(
      showBanner({ inbox: undefined, showWhatsappHealthBanner: false })
    ).toBe(false);
  });

  it('lets only administrators reconnect the channel', () => {
    expect(
      canReauthorize({ isAdmin: true, showReauthorizationBanner: true })
    ).toBe(true);
    expect(
      canReauthorize({ isAdmin: false, showReauthorizationBanner: true })
    ).toBe(false);
  });
});
