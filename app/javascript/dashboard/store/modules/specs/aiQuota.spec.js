import { describe, expect, it, vi } from 'vitest';
import {
  actions,
  mutations,
  SET_AI_QUOTA,
  SET_AI_QUOTA_LOADING,
} from '../aiQuota';
import { aiQuotaAPI } from 'dashboard/api/aiToolsSettings';

vi.mock('dashboard/api/aiToolsSettings', () => ({
  aiQuotaAPI: { get: vi.fn() },
}));

describe('aiQuota store', () => {
  it('maps snake_case quota fields to camelCase dates', () => {
    const state = {};

    mutations[SET_AI_QUOTA](state, {
      enabled: true,
      reset_at: '2026-12-20T00:00:00Z',
      expires_at: null,
    });

    expect(state.resetAt).toBe('2026-12-20T00:00:00Z');
    expect(state.expiresAt).toBeNull();
  });

  it('tracks loading state', () => {
    const state = {};

    mutations[SET_AI_QUOTA_LOADING](state, true);

    expect(state.loading).toBe(true);
  });

  it('fetches the quota', async () => {
    aiQuotaAPI.get.mockResolvedValue({ data: { enabled: true, mode: 'credit', remaining: 3 } });
    const commit = vi.fn();

    await actions.get({ commit });

    expect(commit).toHaveBeenCalledWith(SET_AI_QUOTA_LOADING, true);
    expect(commit).toHaveBeenCalledWith(SET_AI_QUOTA, {
      enabled: true,
      mode: 'credit',
      remaining: 3,
    });
    expect(commit).toHaveBeenCalledWith(SET_AI_QUOTA_LOADING, false);
  });
});
