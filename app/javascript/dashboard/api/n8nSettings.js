/* eslint-disable max-classes-per-file */
/* global axios */
import ApiClient from './ApiClient';

class N8nSettingsAPI extends ApiClient {
  constructor(resource) {
    super(resource, { accountScoped: true });
  }
}

class N8nSpokeImportsAPI extends N8nSettingsAPI {
  sync(id) {
    return axios.post(`${this.url}/${id}/sync`);
  }
}

class N8nAiCreditsAPI extends N8nSettingsAPI {
  set(data) {
    return axios.post(`${this.baseUrl()}/ai_credits_set`, data);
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
export const n8nAiUnansweredQueriesAPI = new N8nSettingsAPI(
  'n8n_ai_unanswered_queries'
);
