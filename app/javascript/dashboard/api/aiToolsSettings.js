/* eslint-disable max-classes-per-file */
/* global axios */
import ApiClient from './ApiClient';

class AiToolsSettingsAPI extends ApiClient {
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

    if (this.resource === 'ai_tools_hub_configs') {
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

    if (this.resource === 'ai_availability') {
      return `/super_admin/ai_packages/${this.superAdminAccountId}/ai_availability`;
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

class AiToolsSpokeImportsAPI extends AiToolsSettingsAPI {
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

class AiToolsAiCreditsAPI extends AiToolsSettingsAPI {
  set(data) {
    return axios.post(`${this.url}_set`, data);
  }
}

export const aiToolsHubConfigsAPI = new AiToolsSettingsAPI(
  'ai_tools_hub_configs'
);
export const aiToolsHubGlobalVarsAPI = new AiToolsSettingsAPI(
  'ai_tools_hub_global_vars'
);
class AiToolsSpokeConfigsAPI extends AiToolsSettingsAPI {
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

class AiToolsRagSourcesAPI extends AiToolsSettingsAPI {
  getUploadLimits() {
    return axios.get(`${this.url}/upload_limits`);
  }
}

export const aiToolsSpokeConfigsAPI = new AiToolsSpokeConfigsAPI(
  'ai_tools_spoke_configs'
);
export const aiToolsSpokeImportsAPI = new AiToolsSpokeImportsAPI(
  'ai_tools_spoke_imports'
);
export const aiToolsRagSourcesAPI = new AiToolsRagSourcesAPI(
  'ai_tools_rag_sources'
);
export const aiToolsAiGapFaqEntriesAPI = new AiToolsSettingsAPI(
  'ai_tools_ai_gap_faq_entries'
);
export const aiToolsRagRunsAPI = new AiToolsSettingsAPI('ai_tools_rag_runs');
export const aiToolsRagUploadsAPI = new AiToolsSettingsAPI(
  'ai_tools_rag_uploads'
);
export const aiToolsLimitsAPI = new AiToolsSettingsAPI('ai_tools_limits');
export const aiQuotaAPI = new AiToolsSettingsAPI('ai_quota');
export const aiCreditsAPI = new AiToolsAiCreditsAPI('ai_credits');
export const aiToolsAiPlaygroundAPI = new AiToolsSettingsAPI(
  'ai_tools_ai_playground'
);
class AiToolsAiUnansweredQueriesAPI extends AiToolsSettingsAPI {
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

export const aiToolsAiUnansweredQueriesAPI = new AiToolsAiUnansweredQueriesAPI(
  'ai_tools_ai_unanswered_queries'
);

class AiToolsAiPrivacyAPI extends AiToolsSettingsAPI {
  getSettings() {
    return axios.get(this.url);
  }

  updateSettings(piiGuardEnabled) {
    return axios.patch(this.url, { pii_guard_enabled: piiGuardEnabled });
  }
}

class AiToolsAiAssistantAPI extends AiToolsSettingsAPI {
  getSettings() {
    return axios.get(this.url);
  }

  updateSettings(settings) {
    return axios.patch(this.url, settings);
  }
}

class AiToolsAiHandoffAPI extends AiToolsSettingsAPI {
  getSettings() {
    return axios.get(this.url);
  }

  updateSettings(aiOnlyMode) {
    return axios.patch(this.url, { ai_only_mode: aiOnlyMode });
  }
}

class AiToolsAiCacheAPI extends AiToolsSettingsAPI {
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

export const aiToolsAiAssistantAPI = new AiToolsAiAssistantAPI(
  'ai_tools_ai_assistant'
);
export const aiToolsAiHandoffAPI = new AiToolsAiHandoffAPI('ai_handoff');
export const aiToolsAiCacheAPI = new AiToolsAiCacheAPI('ai_cache');

class AiToolsGapFeatureAPI extends AiToolsSettingsAPI {
  getSettings(params) {
    return axios.get(this.url, params ? { params } : undefined);
  }

  updateSettings(settings) {
    return axios.patch(this.url, settings);
  }
}

class AiToolsAiAvailabilityAPI extends AiToolsGapFeatureAPI {
  getSettings() {
    return axios.get(this.url);
  }

  updateSettings(enabled) {
    return axios.patch(this.url, { enabled });
  }
}

export const aiToolsAiAvailabilityAPI = new AiToolsAiAvailabilityAPI(
  'ai_availability'
);

export const aiToolsModelProvidersAPI = new AiToolsGapFeatureAPI(
  'model_providers'
);
export const aiToolsRagImageSettingsAPI = new AiToolsGapFeatureAPI(
  'rag_image_settings'
);
export const aiToolsRagUploadSettingsAPI = new AiToolsGapFeatureAPI(
  'rag_upload_settings'
);
export const aiToolsRagMediaSettingsAPI = new AiToolsGapFeatureAPI(
  'rag_media_settings'
);
export const aiToolsSpokeLimitsAPI = new AiToolsGapFeatureAPI('spoke_limits');
export const aiToolsSpokeRoutingAPI = new AiToolsGapFeatureAPI('spoke_routing');
export const aiToolsHumanTakeoverAPI = new AiToolsGapFeatureAPI(
  'human_takeover'
);
export const aiToolsSpokeDescribeAPI = new AiToolsGapFeatureAPI(
  'spoke_describe'
);
export const aiToolsReplySuggestionAPI = new AiToolsGapFeatureAPI(
  'reply_suggestion'
);
export const aiToolsReplySuggestionAccountAPI = new AiToolsGapFeatureAPI(
  'ai_tools_ai_reply_suggestion'
);
export const aiToolsPlaygroundLimitAPI = new AiToolsGapFeatureAPI(
  'playground_limit'
);
export const aiToolsReindexCooldownAPI = new AiToolsGapFeatureAPI(
  'reindex_cooldown'
);
export const aiToolsReindexScheduleAPI = new AiToolsGapFeatureAPI(
  'reindex_schedule'
);
export const aiToolsGapFeatureAPI = new AiToolsGapFeatureAPI('gap_feature');
export const aiToolsActionChargesAPI = new AiToolsGapFeatureAPI(
  'ai_action_charges'
);
export const aiToolsAiUsageAPI = new AiToolsGapFeatureAPI('ai_usage');
export const aiToolsAssistantSettingsAPI = new AiToolsGapFeatureAPI(
  'assistant_settings'
);
export const aiToolsMessageSettingsAPI = new AiToolsGapFeatureAPI(
  'message_settings'
);
export const aiToolsBehaviorSettingsAPI = new AiToolsGapFeatureAPI(
  'behavior_settings'
);
export const aiToolsBuiltinIntentSettingsAPI = new AiToolsGapFeatureAPI(
  'builtin_intent_settings'
);
export const aiToolsOpenRouterSettingsAPI = new AiToolsGapFeatureAPI(
  'openrouter_settings'
);
export const aiToolsSpokeAllowedHostsSettingsAPI = new AiToolsGapFeatureAPI(
  'spoke_allowed_hosts'
);
export const aiToolsPackageLimitSettingsAPI = new AiToolsGapFeatureAPI(
  'package_limit_settings'
);
export const aiToolsPiiSettingsAPI = new AiToolsGapFeatureAPI('pii_settings');
export const aiToolsRateLimitSettingsAPI = new AiToolsGapFeatureAPI(
  'rate_limit_settings'
);
export const aiToolsDebugSettingsAPI = new AiToolsGapFeatureAPI(
  'debug_settings'
);
export const aiToolsAiPrivacyAPI = new AiToolsAiPrivacyAPI(
  'ai_tools_ai_privacy'
);
export const aiToolsAiIntentRulesAPI = new AiToolsSettingsAPI(
  'ai_tools_ai_intent_rules'
);
