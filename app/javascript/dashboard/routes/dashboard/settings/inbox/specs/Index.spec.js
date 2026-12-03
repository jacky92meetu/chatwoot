import { mount } from '@vue/test-utils';
import inboxMgmt from 'dashboard/i18n/locale/en/inboxMgmt.json';
import Index from '../Index.vue';

const lookup = key =>
  key.split('.').reduce((node, part) => node?.[part], inboxMgmt);

const translate = (key, named = {}) =>
  String(lookup(key) ?? key).replace(
    /\{(\w+)\}/g,
    (match, name) => named[name] ?? match
  );

const { inboxes } = vi.hoisted(() => ({
  inboxes: [
    {
      id: 1,
      name: 'Personal WhatsApp',
      channel_type: 'Channel::Api',
      personal_whatsapp: true,
      personal_whatsapp_phone_number: '+15551234567',
      whatsapp_health: {
        state: 'disconnected',
        needs_attention: true,
        last_checked_at: '2026-12-03T06:00:00Z',
      },
    },
    {
      id: 2,
      name: 'Website',
      channel_type: 'Channel::WebWidget',
      website_url: 'https://example.com',
    },
  ],
}));

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: (key, named) => translate(key, named),
    te: key => lookup(key) !== undefined,
  }),
}));

vi.mock('dashboard/composables/store', async () => {
  const { ref } = await import('vue');
  return {
    useStoreGetters: () => ({
      'inboxes/getUIFlags': ref({ isFetching: false }),
    }),
    useStore: () => ({ dispatch: vi.fn() }),
    useMapGetter: () => ref(inboxes),
  };
});

vi.mock('dashboard/composables/useAdmin', () => ({
  useAdmin: () => ({ isAdmin: () => true }),
}));

const mountIndex = () =>
  mount(Index, {
    global: {
      mocks: { $t: translate },
      stubs: {
        SettingsLayout: {
          template: '<div><slot name="header" /><slot name="body" /></div>',
        },
        BaseSettingsHeader: {
          template: '<div><slot name="count" /><slot name="actions" /></div>',
        },
        ChannelName: true,
        ChannelIcon: true,
        Avatar: true,
        Button: true,
        RouterLink: { template: '<a><slot /></a>' },
        WootConfirmDeleteModal: true,
      },
    },
  });

describe('Inbox settings list', () => {
  it('shows the WhatsApp connection status for personal WhatsApp inboxes', () => {
    const wrapper = mountIndex();

    const status = wrapper.find('[data-test-id="whatsapp-connection-status"]');
    expect(status.exists()).toBe(true);
    expect(status.text()).toContain('Disconnected');
  });

  it('does not show a connection status for other channels', () => {
    const wrapper = mountIndex();

    expect(
      wrapper.findAll('[data-test-id="whatsapp-connection-status"]')
    ).toHaveLength(1);
  });
});
