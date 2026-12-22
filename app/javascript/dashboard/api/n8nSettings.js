/* eslint-disable max-classes-per-file */
/* global axios */
import ApiClient from './ApiClient';

class N8nSettingsAPI extends ApiClient {
  constructor(resource) {
    super(resource, { accountScoped: true });
    this.superAdminAccountId = null;
  }

  bulk(payload) {
    return axios.post(this.url + '/bulk', payload);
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
    if (this.resource === 'ai_usage') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/ai_usage`;
    }
    if (this.resource === 'ai_credits') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/ai_credits`;
    }

    if (this.resource === 'ai_cache') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/ai_cache`;
    }

    if (this.resource === 'reindex_schedule') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/reindex_schedule`;
    }
    if (this.resource === 'model_providers') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/model_providers`;
    }
    if (this.resource === 'rag_image_settings') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/rag_image_settings`;
    }
    if (this.resource === 'rag_media_settings') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/rag_media_settings`;
    }
    if (this.resource === 'rag_upload_settings') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/rag_upload_settings`;
    }
    if (this.resource === 'reindex_cooldown') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/reindex_cooldown`;
    }

    if (this.resource === 'spoke_limits') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/spoke_limits`;
    }

    if (this.resource === 'spoke_routing') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/spoke_routing`;
    }

    if (this.resource === 'human_takeover') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/human_takeover`;
    }

    if (this.resource === 'ai_handoff') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/ai_handoff`;
    }

    if (this.resource === 'spoke_describe') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/spoke_describe`;
    }

    if (this.resource === 'reply_suggestion') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/reply_suggestion`;
    }

    if (this.resource === 'playground_limit') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/playground_limit`;
    }

    if (this.resource === 'gap_feature') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/gap_feature`;
    }

    if (this.resource === 'ai_action_charges') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/ai_action_charges`;
    }

    if (
      [
        'assistant_settings',
        'message_settings',
        'behavior_settings',
        'builtin_intent_settings',
        'openrouter_settings',
        'spoke_allowed_hosts',
        'package_limit_settings',
        'pii_settings',
        'rate_limit_settings',
        'debug_settings',
      ].includes(this.resource)
    ) {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/${this.resource}`;
    }

    return super.url;
  }
}

class N8nSpokeImportsAPI extends N8nSettingsAPI {
  preview(url) {
    return axios.post(`${this.url}/preview`, { url });
  }

  sync(id) {
    return axios.post(`${this.url}/${id}/sync`);
  }

  describeProgress() {
    return axios.get(`${this.url}/describe_progress`);
  }
}

class N8nAiCreditsAPI extends N8nSettingsAPI {
  set(data) {
    return axios.post(`${this.url}_set`, data);
  }
}

export const n8nHubConfigsAPI = new N8nSettingsAPI('n8n_hub_configs');
export const n8nHubGlobalVarsAPI = new N8nSettingsAPI('n8n_hub_global_vars');
class N8nSpokeConfigsAPI extends N8nSettingsAPI {
  test(payload) {
    return axios.post(`${this.url}/test`, payload);
  }

  describe(payload) {
    return axios.post(`${this.url}/describe`, payload);
  }

  describeStatus() {
    return axios.get(`${this.url}/describe_status`);
  }

  verify(id, inputs = {}) {
    return axios.post(`${this.url}/${id}/verify`, { inputs });
  }

  startVerifyPending() {
    return axios.post(`${this.url}/verify_pending`);
  }

  verifyPendingStatus() {
    return axios.get(`${this.url}/verify_pending`);
  }
}

class N8nRagSourcesAPI extends N8nSettingsAPI {
  getUploadLimits() {
    return axios.get(`${this.url}/upload_limits`);
  }
}

export const n8nSpokeConfigsAPI = new N8nSpokeConfigsAPI('n8n_spoke_configs');
export const n8nSpokeImportsAPI = new N8nSpokeImportsAPI('n8n_spoke_imports');
export const n8nRagSourcesAPI = new N8nRagSourcesAPI('n8n_rag_sources');
export const n8nAiGapFaqEntriesAPI = new N8nSettingsAPI(
  'n8n_ai_gap_faq_entries'
);
export const n8nRagRunsAPI = new N8nSettingsAPI('n8n_rag_runs');
export const n8nRagUploadsAPI = new N8nSettingsAPI('n8n_rag_uploads');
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

  analyze(id, dataUrl) {
    return axios.post(`${this.url}/${id}/analyze`, { data_url: dataUrl });
  }

  approve(id, payload) {
    return axios.post(`${this.url}/${id}/approve`, payload);
  }

  manualFix(id, payload) {
    return axios.post(`${this.url}/${id}/manual_fix`, payload);
  }

  addIntentKeyword(id, payload) {
    return axios.post(`${this.url}/${id}/add_intent_keyword`, payload);
  }

  revert(id) {
    return axios.post(`${this.url}/${id}/revert`);
  }

  duplicates(id, params) {
    return axios.get(`${this.url}/${id}/duplicates`, { params });
  }

  approveSpoke(id, payload) {
    return axios.post(`${this.url}/${id}/approve_spoke`, payload);
  }

  testFaq(id, payload) {
    return axios.post(`${this.url}/${id}/test_faq`, payload);
  }

  testDraft(id, payload) {
    return axios.post(`${this.url}/${id}/test_draft`, payload);
  }

  testSpoke(id, payload) {
    return axios.post(`${this.url}/${id}/test_spoke`, payload);
  }

  reject(id) {
    return axios.post(`${this.url}/${id}/reject`);
  }
}

export const n8nAiUnansweredQueriesAPI = new N8nAiUnansweredQueriesAPI(
  'n8n_ai_unanswered_queries'
);

class N8nAiPrivacyAPI extends N8nSettingsAPI {
  getSettings() {
    return axios.get(this.url);
  }

  updateSettings(piiGuardEnabled) {
    return axios.patch(this.url, { pii_guard_enabled: piiGuardEnabled });
  }
}

class N8nAiAssistantAPI extends N8nSettingsAPI {
  getSettings() {
    return axios.get(this.url);
  }

  updateSettings(settings) {
    return axios.patch(this.url, settings);
  }
}

class N8nAiHandoffAPI extends N8nSettingsAPI {
  getSettings() {
    return axios.get(this.url);
  }

  updateSettings(aiOnlyMode) {
    return axios.patch(this.url, { ai_only_mode: aiOnlyMode });
  }
}

class N8nAiCacheAPI extends N8nSettingsAPI {
  getSettings() {
    return axios.get(this.url);
  }

  updateSettings(settings) {
    return axios.patch(this.url, settings);
  }

  clear() {
    return axios.delete(this.url);
  }
}

export const n8nAiAssistantAPI = new N8nAiAssistantAPI('n8n_ai_assistant');
export const n8nAiHandoffAPI = new N8nAiHandoffAPI('ai_handoff');
export const n8nAiCacheAPI = new N8nAiCacheAPI('ai_cache');

class N8nGapFeatureAPI extends N8nSettingsAPI {
  getSettings() {
    return axios.get(this.url);
  }

  updateSettings(settings) {
    return axios.patch(this.url, settings);
  }
}

export const n8nModelProvidersAPI = new N8nGapFeatureAPI('model_providers');
export const n8nRagImageSettingsAPI = new N8nGapFeatureAPI(
  'rag_image_settings'
);
export const n8nRagUploadSettingsAPI = new N8nGapFeatureAPI(
  'rag_upload_settings'
);
export const n8nRagMediaSettingsAPI = new N8nGapFeatureAPI(
  'rag_media_settings'
);
export const n8nSpokeLimitsAPI = new N8nGapFeatureAPI('spoke_limits');
export const n8nSpokeRoutingAPI = new N8nGapFeatureAPI('spoke_routing');
export const n8nHumanTakeoverAPI = new N8nGapFeatureAPI('human_takeover');
export const n8nSpokeDescribeAPI = new N8nGapFeatureAPI('spoke_describe');
export const n8nReplySuggestionAPI = new N8nGapFeatureAPI('reply_suggestion');
export const n8nReplySuggestionAccountAPI = new N8nGapFeatureAPI(
  'n8n_ai_reply_suggestion'
);
export const n8nPlaygroundLimitAPI = new N8nGapFeatureAPI('playground_limit');
export const n8nReindexCooldownAPI = new N8nGapFeatureAPI('reindex_cooldown');
export const n8nReindexScheduleAPI = new N8nGapFeatureAPI('reindex_schedule');
export const n8nGapFeatureAPI = new N8nGapFeatureAPI('gap_feature');
export const n8nActionChargesAPI = new N8nGapFeatureAPI('ai_action_charges');
export const n8nAiUsageAPI = new N8nGapFeatureAPI('ai_usage');
export const n8nAssistantSettingsAPI = new N8nGapFeatureAPI(
  'assistant_settings'
);
export const n8nMessageSettingsAPI = new N8nGapFeatureAPI('message_settings');
export const n8nBehaviorSettingsAPI = new N8nGapFeatureAPI('behavior_settings');
export const n8nBuiltinIntentSettingsAPI = new N8nGapFeatureAPI(
  'builtin_intent_settings'
);
export const n8nOpenRouterSettingsAPI = new N8nGapFeatureAPI(
  'openrouter_settings'
);
export const n8nSpokeAllowedHostsSettingsAPI = new N8nGapFeatureAPI(
  'spoke_allowed_hosts'
);
export const n8nPackageLimitSettingsAPI = new N8nGapFeatureAPI(
  'package_limit_settings'
);
export const n8nPiiSettingsAPI = new N8nGapFeatureAPI('pii_settings');
export const n8nRateLimitSettingsAPI = new N8nGapFeatureAPI(
  'rate_limit_settings'
);
export const n8nDebugSettingsAPI = new N8nGapFeatureAPI('debug_settings');
export const n8nAiPrivacyAPI = new N8nAiPrivacyAPI('n8n_ai_privacy');
export const n8nAiIntentRulesAPI = new N8nSettingsAPI('n8n_ai_intent_rules');
