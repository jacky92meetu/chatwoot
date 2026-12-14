import Settings from '../Settings.vue';

const computeWhatsappUnauthorized = context =>
  Settings.computed.whatsappUnauthorized.call(context);

const computeTabs = ({ inbox, agentBotsEnabled = false }) =>
  Settings.computed.tabs.call({
    $t: key => key,
    accountId: 1,
    inbox,
    isAgentBotsEnabled: agentBotsEnabled,
    isPersonalWhatsappInbox: inbox.personal_whatsapp === true,
    isAWebWidgetInbox: false,
    isATwilioChannel: false,
    isALineChannel: false,
    isAPIInbox: inbox.channel_type === 'Channel::Api',
    isAnEmailChannel: false,
    isAWhatsAppCloudChannel: false,
    shouldShowWhatsAppConfiguration: false,
    shouldShowTwilioHealth: false,
  });

describe('Inbox Settings', () => {
  it('shows WhatsApp reauthorization for embedded signup inboxes without checking account feature flags', () => {
    const isFeatureEnabledonAccount = vi.fn(() => false);

    const result = computeWhatsappUnauthorized({
      accountId: 1,
      isAWhatsAppCloudChannel: true,
      isEmbeddedSignupWhatsApp: true,
      isFeatureEnabledonAccount,
      isOnChatwootCloud: true,
      inbox: {
        reauthorization_required: true,
      },
    });

    expect(result).toBe(true);
    expect(isFeatureEnabledonAccount).not.toHaveBeenCalled();
  });

  it('does not show WhatsApp reauthorization for manual WhatsApp inboxes', () => {
    const result = computeWhatsappUnauthorized({
      isAWhatsAppCloudChannel: true,
      isEmbeddedSignupWhatsApp: false,
      inbox: {
        reauthorization_required: true,
      },
    });

    expect(result).toBe(false);
  });

  it('shows the Bot Configuration tab for Personal WhatsApp inboxes even without Agent Bots', () => {
    const tabs = computeTabs({
      inbox: { channel_type: 'Channel::Api', personal_whatsapp: true },
      agentBotsEnabled: false,
    });
    const keys = tabs.map(tab => tab.key);

    expect(keys).toContain('configuration');
    expect(keys).toContain('bot-configuration');
  });

  it('does not show the Bot Configuration tab for non-personal API inboxes without Agent Bots', () => {
    const tabs = computeTabs({
      inbox: { channel_type: 'Channel::Api', personal_whatsapp: false },
      agentBotsEnabled: false,
    });

    expect(tabs.map(tab => tab.key)).not.toContain('bot-configuration');
  });

  it('shows the Bot Configuration tab for non-personal inboxes when Agent Bots is enabled', () => {
    const tabs = computeTabs({
      inbox: { channel_type: 'Channel::Api', personal_whatsapp: false },
      agentBotsEnabled: true,
    });

    expect(tabs.map(tab => tab.key)).toContain('bot-configuration');
  });
});
