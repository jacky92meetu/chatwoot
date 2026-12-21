import { mount } from '@vue/test-utils';
import { ref } from 'vue';
import SidebarAiQuota from '../SidebarAiQuota.vue';

const baseQuota = {
  enabled: true,
  mode: 'credit',
  unlimited: false,
  remaining: 5,
  resetAt: null,
  expiresAt: null,
  low: false,
  exhausted: false,
};

const quota = ref({ ...baseQuota });

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: (key, params) => {
      if (params?.count) return `${key}:${params.count}`;
      if (params?.name) return `${key}:${params.name}`;
      return key;
    },
  }),
}));

vi.mock('vuex', () => ({
  useStore: () => ({ dispatch: vi.fn() }),
}));

vi.mock('dashboard/composables/store', () => ({
  useMapGetter: () => quota,
}));

const mountComponent = props =>
  mount(SidebarAiQuota, {
    props,
    global: {
      directives: { tooltip: {} },
    },
  });

describe('SidebarAiQuota', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    quota.value = { ...baseQuota };
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('renders the remaining credit count', () => {
    const wrapper = mountComponent({ isCollapsed: false });

    expect(wrapper.text()).toContain('SIDEBAR_ITEMS.AI_QUOTA.BALANCE:5');
  });

  it('renders used and limit in cycle mode', () => {
    quota.value = {
      ...quota.value,
      mode: 'cycle',
      used: 120,
      limit: 1000,
      remaining: 880,
    };

    const wrapper = mountComponent({ isCollapsed: false });

    expect(wrapper.text()).toContain('SIDEBAR_ITEMS.AI_QUOTA.USAGE');
  });

  it('shows the package name and hides details after the reset info', () => {
    quota.value = {
      ...quota.value,
      mode: 'cycle',
      used: 120,
      limit: 1000,
      remaining: 880,
      packageName: 'Starter',
      resetAt: '2027-01-01T00:00:00Z',
      gap_fix_credits_used: 5,
    };

    const wrapper = mountComponent({ isCollapsed: false });
    const tooltip = wrapper
      .find('[data-test-id="sidebar-ai-quota"]')
      .attributes('aria-label');

    expect(tooltip).toContain('SIDEBAR_ITEMS.AI_QUOTA.PACKAGE:Starter');
    expect(tooltip).toContain('SIDEBAR_ITEMS.AI_QUOTA.RESET');
    expect(tooltip).not.toContain('DETAIL_RAG');
    expect(tooltip).not.toContain('DETAIL_CHARGED');
    expect(tooltip).not.toContain('DETAIL_GAP_FIX');
  });

  it('renders the compact count when collapsed', () => {
    const wrapper = mountComponent({ isCollapsed: true });

    expect(wrapper.text()).toContain('5');
  });

  it('hides when AI quota is not enabled', () => {
    quota.value = { ...quota.value, enabled: false };

    const wrapper = mountComponent({ isCollapsed: false });

    expect(wrapper.find('[data-test-id="sidebar-ai-quota"]').exists()).toBe(
      false
    );
  });
});
