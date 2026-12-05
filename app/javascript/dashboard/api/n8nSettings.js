/* eslint-disable max-classes-per-file */
/* global axios */
import ApiClient from './ApiClient';

class N8nSettingsAPI extends ApiClient {
  constructor(resource) {
    super(resource, { accountScoped: true });
    this.superAdminAccountId = null;
  }

  setSuperAdminAccount(accountId) {
    this.superAdminAccountId = accountId || null;
    return this;
  }

  get url() {
    if (!this.superAdminAccountId) return super.url;

    if (this.resource === 'n8n_hub_configs') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/hub_configs`;
    }
    if (this.resource === 'ai_quota') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/ai_quota`;
    }
    if (this.resource === 'ai_credits') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/ai_credits`;
    }

    return super.url;
  }
}

class N8nSpokeImportsAPI extends N8nSettingsAPI {
  sync(id) {
    return axios.post(`${this.url}/${id}/sync`);
  }
}

class N8nAiCreditsAPI extends N8nSettingsAPI {
  set(data) {
    return axios.post(`${this.url}_set`, data);
  }
}

export const n8nHubConfigsAPI = new N8nSettingsAPI('n8n_hub_configs');
export const n8nHubGlobalVarsAPI = new N8nSettingsAPI('n8n_hub_global_vars');
export const n8nSpokeConfigsAPI = new N8nSettingsAPI('n8n_spoke_configs');
export const n8nSpokeImportsAPI = new N8nSpokeImportsAPI('n8n_spoke_imports');
export const n8nRagSourcesAPI = new N8nSettingsAPI('n8n_rag_sources');
export const n8nRagRunsAPI = new N8nSettingsAPI('n8n_rag_runs');
export const n8nLimitsAPI = new N8nSettingsAPI('n8n_limits');
export const aiQuotaAPI = new N8nSettingsAPI('ai_quota');
export const aiCreditsAPI = new N8nAiCreditsAPI('ai_credits');
export const n8nAiPlaygroundAPI = new N8nSettingsAPI('n8n_ai_playground');
class N8nAiUnansweredQueriesAPI extends N8nSettingsAPI {
  getSettings() {
    return axios.get(`${this.url}/settings`);
  }

  updateSettings(settings) {
    return axios.patch(`${this.url}/settings`, { settings });
  }

  analyze(id) {
    return axios.post(`${this.url}/${id}/analyze`);
  }

  analyzeAll() {
    return axios.post(`${this.url}/analyze_all`);
  }

  approve(id, payload) {
    return axios.post(`${this.url}/${id}/approve`, payload);
  }

  reject(id) {
    return axios.post(`${this.url}/${id}/reject`);
  }
}

export const n8nAiUnansweredQueriesAPI = new N8nAiUnansweredQueriesAPI(
  'n8n_ai_unanswered_queries'
);
