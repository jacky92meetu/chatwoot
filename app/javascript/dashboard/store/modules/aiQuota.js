import { aiQuotaAPI } from 'dashboard/api/aiToolsSettings';

export const SET_AI_QUOTA = 'SET_AI_QUOTA';
export const SET_AI_QUOTA_LOADING = 'SET_AI_QUOTA_LOADING';
export const SET_RAG_REINDEX_QUOTA = 'SET_RAG_REINDEX_QUOTA';

const defaultState = {
  enabled: false,
  mode: 'cycle',
  unlimited: true,
  limit: null,
  used: null,
  remaining: null,
  resetAt: null,
  expiresAt: null,
  packageName: null,
  low: false,
  exhausted: false,
  loading: false,
  ragReindex: null,
};

export const state = { ...defaultState };

export const getters = {
  getAiQuota: $state => $state,
  getRagReindexQuota: $state => $state.ragReindex,
};

export const actions = {
  async get({ commit }) {
    commit(SET_AI_QUOTA_LOADING, true);
    try {
      const { data } = await aiQuotaAPI.get();
      commit(SET_AI_QUOTA, data);
      if (data.rag_reindex_quota) {
        commit(SET_RAG_REINDEX_QUOTA, data.rag_reindex_quota);
      }
    } catch {
      // Keep the last known quota when the request fails.
    } finally {
      commit(SET_AI_QUOTA_LOADING, false);
    }
  },
  set({ commit }, data) {
    commit(SET_AI_QUOTA, data);
  },
  setRagReindex({ commit }, data) {
    commit(SET_RAG_REINDEX_QUOTA, data);
  },
};

export const mutations = {
  [SET_AI_QUOTA]($state, data = {}) {
    Object.assign($state, data, {
      resetAt: data.reset_at ?? null,
      expiresAt: data.expires_at ?? null,
      packageName: data.package_name ?? null,
    });
  },
  [SET_AI_QUOTA_LOADING]($state, loading) {
    $state.loading = loading;
  },
  [SET_RAG_REINDEX_QUOTA]($state, data = {}) {
    $state.ragReindex = data;
  },
};

export default {
  namespaced: true,
  state,
  getters,
  actions,
  mutations,
};
