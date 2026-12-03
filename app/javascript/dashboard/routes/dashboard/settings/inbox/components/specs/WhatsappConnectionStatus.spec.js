import { mount } from '@vue/test-utils';
import WhatsappConnectionStatus from '../WhatsappConnectionStatus.vue';
import inboxMgmt from 'dashboard/i18n/locale/en/inboxMgmt.json';

const lookup = key =>
  key.split('.').reduce((node, part) => node?.[part], inboxMgmt);

// Resolve against the real English copy so a missing or renamed key fails the test.
const translate = (key, named = {}) =>
  String(lookup(key) ?? key).replace(
    /\{(\w+)\}/g,
    (match, name) => named[name] ?? match
  );

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: (key, named) => translate(key, named),
    te: key => lookup(key) !== undefined,
  }),
}));

const mountStatus = health =>
  mount(WhatsappConnectionStatus, { props: { health } });

describe('WhatsappConnectionStatus', () => {
  it('renders a connected connection with the teal indicator', () => {
    const wrapper = mountStatus({
      state: 'connected',
      needs_attention: false,
      last_checked_at: '2026-12-03T06:00:00Z',
    });

    expect(wrapper.text()).toContain('Connected');
    expect(wrapper.find('.bg-n-teal-9').exists()).toBe(true);
  });

  it('renders a disconnected connection with the ruby indicator', () => {
    const wrapper = mountStatus({
      state: 'disconnected',
      needs_attention: true,
    });

    expect(wrapper.text()).toContain('Disconnected');
    expect(wrapper.find('.bg-n-ruby-9').exists()).toBe(true);
  });

  it('renders an unrecognised state as unavailable', () => {
    const wrapper = mountStatus({ state: 'mystery', needs_attention: true });

    expect(wrapper.text()).toContain('Status unavailable');
    expect(wrapper.find('.bg-n-slate-9').exists()).toBe(true);
  });

  it('exposes the last checked time through the tooltip label', () => {
    const wrapper = mountStatus({
      state: 'connecting',
      needs_attention: true,
      last_checked_at: '2026-12-03T06:00:00Z',
    });

    const status = wrapper.get('[data-test-id="whatsapp-connection-status"]');
    expect(status.attributes('aria-label')).toContain('Connecting');
    expect(status.attributes('aria-label')).toContain('Last checked');
  });
});
